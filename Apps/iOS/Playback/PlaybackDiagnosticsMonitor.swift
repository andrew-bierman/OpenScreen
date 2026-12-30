import AVFoundation
import CastCore
import Foundation
import Observation

/// Live `AVPlayer` telemetry observer that feeds `PlaybackDiagnosticsLog` and `ABRHealthAnalyzer`
/// with strictly redacted playback events (startup latency, stalls, variant switches, bitrate, recovery).
@MainActor
@Observable
final class PlaybackDiagnosticsMonitor {
    private(set) var log = PlaybackDiagnosticsLog()
    private(set) var observedBitrateBps: Double?
    private(set) var indicatedBitrateBps: Double?
    private(set) var sessionStartDate: Date?

    @ObservationIgnored private weak var observedPlayer: AVPlayer?
    @ObservationIgnored private var timeControlObservation: NSKeyValueObservation?
    @ObservationIgnored private var currentItemObservation: NSKeyValueObservation?
    @ObservationIgnored private var stalledObserver: (any NSObjectProtocol)?
    @ObservationIgnored private var accessLogObserver: (any NSObjectProtocol)?

    @ObservationIgnored private var currentSource: MediaCandidate?
    @ObservationIgnored private var activeStallStart: Date?
    @ObservationIgnored private var loadStartedAt: Date?
    @ObservationIgnored private var recordedStartupForCurrentItem = false
    @ObservationIgnored private var lastAccessLogCount = 0
    @ObservationIgnored private var lastRecordedHeight: Int?
    @ObservationIgnored private var recoveryAttempts = 0

    func attach(to playback: PlaybackController) {
        syncSource(playback.queue.current)
        let player = playback.player
        guard observedPlayer !== player else { return }
        detachObservations()
        observedPlayer = player

        timeControlObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            let status = player.timeControlStatus
            let isWaitingToMinimizeStalls = player.reasonForWaitingToPlay == .toMinimizeStalls
            Task { @MainActor [weak self] in
                self?.handleTimeControlStatus(status, isWaitingToMinimizeStalls: isWaitingToMinimizeStalls)
            }
        }

        currentItemObservation = player.observe(\.currentItem, options: [.new]) { [weak self] player, _ in
            let hasItem = player.currentItem != nil
            Task { @MainActor [weak self] in
                self?.handleCurrentItemChanged(hasItem: hasItem)
            }
        }

        stalledObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemPlaybackStalled,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let item = notification.object as? AVPlayerItem else { return }
            MainActor.assumeIsolated {
                guard let self, self.observedPlayer?.currentItem === item else { return }
                self.recordStallStartIfNeeded()
            }
        }

        accessLogObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemNewAccessLogEntry,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let item = notification.object as? AVPlayerItem else { return }
            MainActor.assumeIsolated {
                guard let self, self.observedPlayer?.currentItem === item else { return }
                self.ingestLatestAccessLogEvent()
            }
        }
    }

    func detach() {
        detachObservations()
        observedPlayer = nil
    }

    func syncSource(_ source: MediaCandidate?) {
        if currentSource?.isPrivate == true, source?.id != currentSource?.id {
            // Drop any buffered session data immediately when leaving a private item.
            clear()
        }
        guard currentSource?.id != source?.id else { return }
        currentSource = source
        activeStallStart = nil
        recordedStartupForCurrentItem = false
        lastAccessLogCount = 0
        if observedBitrateBps != nil { observedBitrateBps = nil }
        if indicatedBitrateBps != nil { indicatedBitrateBps = nil }
        recoveryAttempts = 0
        if source != nil {
            let now = Date()
            if sessionStartDate == nil { sessionStartDate = now }
            loadStartedAt = now
        } else {
            loadStartedAt = nil
            if sessionStartDate != nil { sessionStartDate = nil }
        }
    }

    func recordQualitySwitch(
        from previous: HLSQualityPreference,
        to updated: HLSQualityPreference,
        variants: [HLSVariant]
    ) {
        guard previous != updated else { return }
        let fromVariant = PlaybackQualityPolicy.selectVariant(from: variants, preference: previous)?.variant
        let toVariant = PlaybackQualityPolicy.selectVariant(from: variants, preference: updated)?.variant
        let fromHeight = previous == .auto ? lastRecordedHeight : fromVariant?.height
        let toHeight = updated == .auto ? nil : toVariant?.height
        lastRecordedHeight = toHeight
        log.record(
            kind: .variantSwitch(fromHeight: fromHeight, toHeight: toHeight, bandwidth: toVariant?.bandwidth),
            source: redactedCurrentSource
        )
    }

    func recordSeekLatency(milliseconds: Double) {
        guard milliseconds.isFinite, milliseconds >= 0 else { return }
        log.record(kind: .seekLatency(milliseconds: milliseconds), source: redactedCurrentSource)
    }

    func healthReport(
        variants: [HLSVariant],
        preference: HLSQualityPreference,
        now: Date = Date()
    ) -> ABRHealthReport {
        let elapsed = sessionStartDate.map { max(0, now.timeIntervalSince($0)) } ?? 0
        return ABRHealthAnalyzer.analyze(
            events: log.events,
            sessionDurationSeconds: elapsed,
            availableVariants: variants,
            currentPreference: preference,
            now: now
        )
    }

    func redactedMarkdown(variants: [HLSVariant], preference: HLSQualityPreference) -> String {
        let report = healthReport(variants: variants, preference: preference)
        return log.exportMarkdown(healthReport: report)
    }

    func clear() {
        log.clear()
        activeStallStart = nil
        if observedBitrateBps != nil { observedBitrateBps = nil }
        if indicatedBitrateBps != nil { indicatedBitrateBps = nil }
        recoveryAttempts = 0
        let updatedStart = currentSource != nil ? Date() : nil
        if sessionStartDate != updatedStart { sessionStartDate = updatedStart }
    }

    // MARK: - Private

    private var redactedCurrentSource: RedactedURL {
        RedactedURL.redact(currentSource?.url, isPrivate: currentSource?.isPrivate ?? false)
    }

    private func detachObservations() {
        timeControlObservation = nil
        currentItemObservation = nil
        if let stalledObserver {
            NotificationCenter.default.removeObserver(stalledObserver)
            self.stalledObserver = nil
        }
        if let accessLogObserver {
            NotificationCenter.default.removeObserver(accessLogObserver)
            self.accessLogObserver = nil
        }
    }

    private func handleCurrentItemChanged(hasItem: Bool) {
        lastAccessLogCount = 0
        recordedStartupForCurrentItem = false
        if hasItem {
            if activeStallStart != nil {
                recoveryAttempts += 1
            }
            loadStartedAt = Date()
            if sessionStartDate == nil {
                sessionStartDate = loadStartedAt
            }
        } else {
            activeStallStart = nil
            loadStartedAt = nil
        }
    }

    private func handleTimeControlStatus(
        _ status: AVPlayer.TimeControlStatus,
        isWaitingToMinimizeStalls: Bool
    ) {
        switch status {
        case .waitingToPlayAtSpecifiedRate:
            if isWaitingToMinimizeStalls && recordedStartupForCurrentItem {
                recordStallStartIfNeeded()
            }
        case .playing:
            let now = Date()
            if !recordedStartupForCurrentItem, let started = loadStartedAt {
                recordedStartupForCurrentItem = true
                let latencyMs = max(0, now.timeIntervalSince(started) * 1000.0)
                log.record(kind: .startupLatency(milliseconds: latencyMs), source: redactedCurrentSource, at: now)
            }
            if let stallStart = activeStallStart {
                let durationMs = max(0, now.timeIntervalSince(stallStart) * 1000.0)
                activeStallStart = nil
                log.record(kind: .stallEnd(durationMilliseconds: durationMs), source: redactedCurrentSource, at: now)
                if recoveryAttempts > 0 {
                    log.record(kind: .httpRecovery(attempt: recoveryAttempts, succeeded: true), source: redactedCurrentSource, at: now)
                }
            }
        case .paused:
            break
        @unknown default:
            break
        }
    }

    private func recordStallStartIfNeeded() {
        guard activeStallStart == nil else { return }
        let now = Date()
        activeStallStart = now
        log.record(kind: .stallStart, source: redactedCurrentSource, at: now)
    }

    private func ingestLatestAccessLogEvent() {
        guard let events = observedPlayer?.currentItem?.accessLog()?.events,
              events.count > lastAccessLogCount,
              let latest = events.last else {
            return
        }
        lastAccessLogCount = events.count
        if latest.observedBitrate > 0, observedBitrateBps != latest.observedBitrate {
            observedBitrateBps = latest.observedBitrate
        }
        if latest.indicatedBitrate > 0, indicatedBitrateBps != latest.indicatedBitrate {
            indicatedBitrateBps = latest.indicatedBitrate
        }
        if !recordedStartupForCurrentItem, latest.startupTime > 0 {
            recordedStartupForCurrentItem = true
            log.record(
                kind: .startupLatency(milliseconds: latest.startupTime * 1000.0),
                source: redactedCurrentSource
            )
        }
    }
}
