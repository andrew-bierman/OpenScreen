import CastCore
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Liquid Glass Stats-for-Nerds playback diagnostics inspector sheet showing live ABR health,
/// startup/rebuffer metrics, active HLS variant ladder, redacted event timeline, and one-tap
/// redacted Markdown export.
struct PlaybackDiagnosticsSheet: View {
    let monitor: PlaybackDiagnosticsMonitor
    let playback: PlaybackController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var copiedDiagnostics = false
    @State private var copyFeedbackToken = 0

    var body: some View {
        let variants = playback.orderedVariants
        let preference = playback.qualityPreference
        let report = monitor.healthReport(variants: variants, preference: preference)
        let recentEvents = Array(monitor.log.events.reversed())
        let activeSelection = PlaybackQualityPolicy.selectVariant(from: variants, preference: preference)

        NavigationStack {
            List {
                Section {
                    healthHeaderCard(report: report)
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                        .listRowBackground(Color.clear)
                }

                if let recommendation = report.recommendation {
                    Section("ABR Recommendation") {
                        VStack(alignment: .leading, spacing: 10) {
                            Label(recommendation.reason, systemImage: "gauge.with.dots.needle.33percent")
                                .font(.subheadline)
                                .foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                            Button("Apply Recommended Quality Cap", systemImage: "checkmark.shield") {
                                playback.selectQuality(recommendation.suggestedPreference)
                                AccessibilityNotification.Announcement("Applied recommended quality cap").post()
                            }
                            .buttonStyle(.borderedProminent)
                            .accessibilityIdentifier("applyRecommendedQualityCapButton")
                            .accessibilityHint("Limits HLS quality to stabilize buffering")
                        }
                        .padding(.vertical, 4)
                    }
                }

                Section("Metrics") {
                    metricRow("Startup (TTFF)", value: formatMs(report.startupLatencyMs))
                    metricRow("Rebuffer Ratio", value: String(format: "%.1f%%", report.rebufferRatio * 100.0))
                    metricRow(
                        "Stalls",
                        value: "\(report.stallCount) (\(String(format: "%.1f", report.stallFrequencyPerMinute))/min)"
                    )
                    metricRow("Variant Switches", value: report.isOscillating ? "\(report.variantSwitchCount) (Oscillating)" : "\(report.variantSwitchCount)")
                    if let avgSeek = report.averageSeekLatencyMs {
                        metricRow("Avg Seek Latency", value: formatMs(avgSeek))
                    }
                    if let observed = monitor.observedBitrateBps {
                        metricRow("Observed Bitrate", value: formatBitrate(observed))
                    }
                    if let indicated = monitor.indicatedBitrateBps {
                        metricRow("Indicated Bitrate", value: formatBitrate(indicated))
                    }
                    if report.httpRecoveryAttempts > 0 {
                        metricRow("HTTP Recoveries", value: "\(report.httpRecoverySuccesses)/\(report.httpRecoveryAttempts)")
                    }
                }

                if !variants.isEmpty {
                    Section("Quality Ladder (\(variants.count))") {
                        ForEach(variants) { variant in
                            let isSelected = activeSelection?.variant.id == variant.id
                            HStack(spacing: 10) {
                                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(variantLabel(variant))
                                        .font(.subheadline.weight(isSelected ? .semibold : .regular))
                                    if let bw = variant.bandwidth, bw > 0 {
                                        Text(formatBitrate(Double(bw)))
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                if isSelected {
                                    Text(preference == .auto ? "Auto" : "Active")
                                        .font(.caption.weight(.semibold))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                                        .foregroundStyle(.tint)
                                }
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }

                Section("Redacted Event Timeline (\(recentEvents.count))") {
                    if recentEvents.isEmpty {
                        Text("No telemetry events recorded yet. Playback startup, stalls, and quality switches appear here.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(recentEvents.prefix(40)) { event in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(event.kind.label)
                                        .font(.subheadline.weight(.medium))
                                    Spacer()
                                    Text(event.timestamp, format: .dateTime.hour().minute().second())
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                Text(event.source.value)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                                    .truncationMode(.middle)
                            }
                            .padding(.vertical, 2)
                            .accessibilityElement(children: .combine)
                        }
                    }
                }

                Section {
                    Button {
                        copyRedactedDiagnostics(variants: variants, preference: preference)
                    } label: {
                        Label(
                            copiedDiagnostics ? "Copied Redacted Diagnostics" : "Copy Redacted Diagnostics",
                            systemImage: copiedDiagnostics ? "checkmark.circle.fill" : "doc.on.doc"
                        )
                    }
                    .accessibilityIdentifier("copyRedactedDiagnosticsButton")
                    .accessibilityHint("Copies a privacy-redacted Markdown diagnostics report to the clipboard")

                    if !recentEvents.isEmpty {
                        Button("Clear Telemetry", systemImage: "trash", role: .destructive) {
                            monitor.clear()
                        }
                        .accessibilityIdentifier("clearDiagnosticsButton")
                    }
                } footer: {
                    Text("URLs strip credentials, query parameters, fragments, and signed paths. Private browsing sessions are redacted as \(RedactedURL.privatePlaceholder).")
                }
            }
            .navigationTitle("Playback Diagnostics")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    DoneToolbarButton { dismiss() }
                        .accessibilityHint("Closes Playback Diagnostics")
                }
            }
            .task(id: copyFeedbackToken) {
                guard copiedDiagnostics else { return }
                try? await Task.sleep(for: .seconds(2))
                if !Task.isCancelled {
                    if reduceMotion {
                        copiedDiagnostics = false
                    } else {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            copiedDiagnostics = false
                        }
                    }
                }
            }
            .onDisappear { copiedDiagnostics = false }
        }
        .presentationDetents([.medium, .large])
    }

    private func healthHeaderCard(report: ABRHealthReport) -> some View {
        let tint = statusColor(for: report.status)
        let sourceLabel = RedactedURL.redact(
            playback.queue.current?.url,
            isPrivate: playback.queue.current?.isPrivate ?? false
        ).value

        return OpenScreenGlassContainer(spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                ViewThatFits(in: .horizontal) {
                    HStack {
                        healthBadge(status: report.status, tint: tint)
                        Spacer()
                        Text("\(monitor.log.count)/\(monitor.log.capacity) events")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        healthBadge(status: report.status, tint: tint)
                        Text("\(monitor.log.count)/\(monitor.log.capacity) events")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }

                Text(sourceLabel)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .openScreenGlassSurface(
                in: RoundedRectangle(cornerRadius: 16, style: .continuous),
                tint: tint.opacity(0.22),
                includeLegacyRim: true
            )
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("playbackHealthSummaryCard")
            .accessibilityLabel("Playback health: \(report.status.displayName), source \(sourceLabel)")
        }
    }

    private func healthBadge(status: PlaybackHealthStatus, tint: Color) -> some View {
        Label(status.displayName, systemImage: status.symbolName)
            .font(.headline)
            .foregroundStyle(tint)
    }

    private func metricRow(_ label: String, value: String) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                Text(label)
                Spacer()
                Text(value)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                Text(value)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func statusColor(for status: PlaybackHealthStatus) -> Color {
        switch status {
        case .healthy: .green
        case .degraded: .orange
        case .unstable: .red
        }
    }

    private func variantLabel(_ variant: HLSVariant) -> String {
        if let height = variant.height, height > 0 {
            return "\(height)p"
        }
        if let bw = variant.bandwidth, bw > 0 {
            return formatBitrate(Double(bw))
        }
        return "Adaptive HLS"
    }

    private func formatMs(_ ms: Double?) -> String {
        guard let ms, ms.isFinite, ms >= 0 else { return "—" }
        if ms >= 1000 {
            return String(format: "%.2f s", ms / 1000.0)
        }
        return "\(Int(ms.rounded())) ms"
    }

    private func formatBitrate(_ bps: Double) -> String {
        guard bps.isFinite, bps > 0 else { return "—" }
        if bps >= 1_000_000 {
            return String(format: "%.2f Mbps", bps / 1_000_000.0)
        }
        return "\(Int((bps / 1000.0).rounded())) kbps"
    }

    private func copyRedactedDiagnostics(variants: [HLSVariant], preference: HLSQualityPreference) {
        let report = monitor.redactedMarkdown(variants: variants, preference: preference)
        #if canImport(UIKit)
        UIPasteboard.general.string = report
        #endif
        copiedDiagnostics = true
        copyFeedbackToken += 1
        AccessibilityNotification.Announcement("Copied redacted playback diagnostics").post()
    }
}
