import CastCore
import SwiftUI

/// Liquid Glass iOS/iPadOS TV switcher and live handoff bar for multi-TV fleets.
///
/// Honors `@Environment(\.accessibilityReduceMotion)`, `@Environment(\.dynamicTypeSize)`,
/// and `@Environment(\.accessibilityReduceTransparency)` (via `.openScreenGlassSurface`),
/// with explicit target selection and zero implied synchronized AV playback across screens.
struct MultiTVSwitcherView: View {
    let coordinator: MultiTVCoordinator
    let controllerID: ControllerID
    let activeMedia: MediaCandidate?
    let now: Date
    let onSelectTV: (String) -> Void
    let onHandoff: (String, String) -> Void
    let onRoomAction: (RoomFanOutCommand, String?) -> Void
    let onCancelHandoff: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var selectedRoom: String?

    init(
        coordinator: MultiTVCoordinator,
        controllerID: ControllerID,
        activeMedia: MediaCandidate? = nil,
        now: Date = Date(),
        onSelectTV: @escaping (String) -> Void,
        onHandoff: @escaping (String, String) -> Void,
        onRoomAction: @escaping (RoomFanOutCommand, String?) -> Void,
        onCancelHandoff: @escaping () -> Void = {}
    ) {
        self.coordinator = coordinator
        self.controllerID = controllerID
        self.activeMedia = activeMedia
        self.now = now
        self.onSelectTV = onSelectTV
        self.onHandoff = onHandoff
        self.onRoomAction = onRoomAction
        self.onCancelHandoff = onCancelHandoff
    }

    private var visibleEndpoints: [TVEndpointRecord] {
        let all = coordinator.orderedEndpoints
        guard let selectedRoom else { return all }
        return all.filter {
            $0.room?.caseInsensitiveCompare(selectedRoom) == .orderedSame
        }
    }

    private var canHandoffActiveMedia: Bool {
        guard let activeMedia, !activeMedia.isPrivate else { return false }
        guard let source = coordinator.activeEndpoint, !source.playbackSummary.isPrivate else { return false }
        return !coordinator.handoffPhase.isInProgress
    }

    var body: some View {
        OpenScreenGlassContainer(spacing: 12) {
            VStack(alignment: .leading, spacing: 14) {
                headerSection

                if coordinator.handoffPhase != .idle {
                    handoffBanner
                }

                if !coordinator.rooms.isEmpty {
                    roomFilterStrip
                }

                if visibleEndpoints.isEmpty {
                    emptyStateCard
                } else {
                    VStack(spacing: 10) {
                        ForEach(visibleEndpoints) { endpoint in
                            tvEndpointCard(endpoint)
                        }
                    }
                }

                if !visibleEndpoints.isEmpty {
                    roomFanOutControls
                }

                Text("Each TV plays independently. Switching or handing off never synchronizes audio or video across screens, and private media stays on its original screen.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("multiTVIndependenceNote")
            }
            .padding(16)
            .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: coordinator.activeTVID)
            .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: coordinator.handoffPhase)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("multiTVSwitcher")
    }

    // MARK: - Header

    private var headerSection: some View {
        let onlineCount = coordinator.onlineEndpoints(at: now).count
        let totalCount = coordinator.endpoints.count
        return Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 6) {
                    headerTitle
                    headerCountPill(online: onlineCount, total: totalCount)
                }
            } else {
                HStack(alignment: .center, spacing: 8) {
                    headerTitle
                    Spacer(minLength: 8)
                    headerCountPill(online: onlineCount, total: totalCount)
                }
            }
        }
    }

    private var headerTitle: some View {
        Label("TV Switcher", systemImage: "tv.and.mediabox")
            .font(.headline)
            .accessibilityAddTraits(.isHeader)
    }

    private func headerCountPill(online: Int, total: Int) -> some View {
        Text("\(online) of \(total) online")
            .font(.caption.weight(.semibold))
            .foregroundStyle(online > 0 ? Color.primary : Color.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .openScreenGlassSurface(in: Capsule(), tint: online > 0 ? .green : nil)
            .accessibilityIdentifier("multiTVOnlineCount")
            .accessibilityLabel("\(online) of \(total) TVs online")
    }

    // MARK: - Handoff Banner

    @ViewBuilder
    private var handoffBanner: some View {
        switch coordinator.handoffPhase {
        case .idle:
            EmptyView()
        case .preparing(let plan), .transferring(let plan), .verifying(let plan):
            let targetName = coordinator.endpoints[plan.targetTVID]?.name ?? plan.targetTVID
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                Text(handoffStageMessage(for: coordinator.handoffPhase, targetName: targetName))
                    .font(.subheadline.weight(.medium))
                Spacer(minLength: 8)
                Button("Cancel", role: .cancel, action: onCancelHandoff)
                    .font(.caption.weight(.semibold))
                    .accessibilityIdentifier("multiTVCancelHandoff")
                    .accessibilityLabel("Cancel playback handoff")
                    .accessibilityHint("Stops the in-progress transfer and leaves the current TV unchanged")
            }
            .padding(12)
            .openScreenGlassSurface(
                in: RoundedRectangle(cornerRadius: 16, style: .continuous),
                tint: .accentColor,
                includeLegacyRim: true
            )
            .accessibilityIdentifier("multiTVHandoffBanner")

        case .completed(let plan):
            let targetName = coordinator.endpoints[plan.targetTVID]?.name ?? plan.targetTVID
            Label("Handed off to \(targetName)", systemImage: "checkmark.circle.fill")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.green)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .openScreenGlassSurface(
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous),
                    tint: .green,
                    includeLegacyRim: true
                )
                .accessibilityIdentifier("multiTVHandoffCompletedBanner")

        case .failed(_, let error):
            Label(errorSummary(error), systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.orange)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .openScreenGlassSurface(
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous),
                    tint: .orange,
                    includeLegacyRim: true
                )
                .accessibilityIdentifier("multiTVHandoffFailedBanner")
        }
    }

    // MARK: - Room Filter

    private var roomFilterStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                roomPill(title: "All Rooms", room: nil)
                ForEach(coordinator.rooms, id: \.self) { room in
                    roomPill(title: room, room: room)
                }
            }
        }
        .accessibilityIdentifier("multiTVRoomFilters")
    }

    private func roomPill(title: String, room: String?) -> some View {
        let isSelected = selectedRoom == room
        return Button {
            selectedRoom = room
        } label: {
            Text(title)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
        }
        .buttonStyle(.plain)
        .openScreenGlassSurface(
            in: Capsule(),
            tint: isSelected ? .accentColor : nil,
            interactive: true
        )
        .accessibilityIdentifier("multiTVRoom_\(room ?? "all")")
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityHint("Filters the TV list to \(title)")
    }

    // MARK: - Endpoint Card

    private func tvEndpointCard(_ endpoint: TVEndpointRecord) -> some View {
        let isActive = coordinator.activeTVID == endpoint.id
        let isStale = endpoint.isStale(at: now, threshold: coordinator.staleThreshold)
        let hasConflict = endpoint.activeControllerID != nil && endpoint.activeControllerID != controllerID
        let status = statusBadge(for: endpoint, isActive: isActive, isStale: isStale, hasConflict: hasConflict)
        let canHandoffToThis = canHandoffActiveMedia
            && !isActive
            && !isStale
            && endpoint.isPaired
            && !hasConflict
            && (activeMedia.map { endpoint.capabilities.supports($0.kind) } ?? false)

        return VStack(alignment: .leading, spacing: 10) {
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 6) {
                        endpointTitleBlock(endpoint, isActive: isActive)
                        statusPill(label: status.label, tint: status.tint)
                    }
                } else {
                    HStack(alignment: .top, spacing: 10) {
                        endpointTitleBlock(endpoint, isActive: isActive)
                        Spacer(minLength: 8)
                        statusPill(label: status.label, tint: status.tint)
                    }
                }
            }

            if let detail = playbackDetailLine(endpoint.playbackSummary) {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            actionRow(
                endpoint: endpoint,
                isActive: isActive,
                isStale: isStale,
                hasConflict: hasConflict,
                canHandoffToThis: canHandoffToThis
            )
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .openScreenGlassSurface(
            in: RoundedRectangle(cornerRadius: 20, style: .continuous),
            tint: isActive ? .accentColor : nil,
            includeLegacyRim: true
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("multiTVCard_\(endpoint.id)")
    }

    private func endpointTitleBlock(_ endpoint: TVEndpointRecord, isActive: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Image(systemName: isActive ? "tv.fill" : "tv")
                    .foregroundStyle(isActive ? Color.accentColor : Color.secondary)
                    .accessibilityHidden(true)
                Text(endpoint.name)
                    .font(.subheadline.weight(.semibold))
            }
            if let room = endpoint.room {
                Text(room)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func statusPill(label: String, tint: Color?) -> some View {
        Text(label)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .openScreenGlassSurface(in: Capsule(), tint: tint)
            .accessibilityLabel("Status: \(label)")
    }

    @ViewBuilder
    private func actionRow(
        endpoint: TVEndpointRecord,
        isActive: Bool,
        isStale: Bool,
        hasConflict: Bool,
        canHandoffToThis: Bool
    ) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) {
                actionButtons(
                    endpoint: endpoint,
                    isActive: isActive,
                    isStale: isStale,
                    hasConflict: hasConflict,
                    canHandoffToThis: canHandoffToThis
                )
            }
        } else {
            HStack(spacing: 8) {
                actionButtons(
                    endpoint: endpoint,
                    isActive: isActive,
                    isStale: isStale,
                    hasConflict: hasConflict,
                    canHandoffToThis: canHandoffToThis
                )
            }
        }
    }

    @ViewBuilder
    private func actionButtons(
        endpoint: TVEndpointRecord,
        isActive: Bool,
        isStale: Bool,
        hasConflict: Bool,
        canHandoffToThis: Bool
    ) -> some View {
        Button {
            onSelectTV(endpoint.id)
        } label: {
            Label(isActive ? "Active TV" : "Switch", systemImage: isActive ? "checkmark.circle.fill" : "arrow.triangle.swap")
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
        }
        .buttonStyle(.plain)
        .disabled(isActive || isStale || !endpoint.isPaired || hasConflict)
        .openScreenGlassSurface(
            in: Capsule(),
            tint: isActive ? .green : .accentColor,
            interactive: true
        )
        .accessibilityIdentifier("multiTVSwitch_\(endpoint.id)")
        .accessibilityLabel(isActive ? "\(endpoint.name) is the active TV" : "Switch to \(endpoint.name)")
        .accessibilityHint(
            hasConflict
                ? "Controlled by another device"
                : "Selects \(endpoint.name) as your active playback target"
        )

        if let sourceID = coordinator.activeTVID, canHandoffToThis {
            Button {
                onHandoff(sourceID, endpoint.id)
            } label: {
                Label("Hand off playback", systemImage: "tv.and.hifispeaker.fill")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
            }
            .buttonStyle(.plain)
            .openScreenGlassSurface(in: Capsule(), tint: .accentColor, interactive: true)
            .accessibilityIdentifier("multiTVHandoff_\(endpoint.id)")
            .accessibilityLabel("Hand off playback to \(endpoint.name)")
            .accessibilityHint("Transfers the current public video to \(endpoint.name) at the current timestamp")
        }
    }

    // MARK: - Room Fan-Out Controls

    private var roomFanOutControls: some View {
        let scopeLabel = selectedRoom ?? "All TVs"
        return VStack(alignment: .leading, spacing: 8) {
            Text("\(scopeLabel) Controls")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 8) {
                        fanOutButtons(scopeLabel: scopeLabel)
                    }
                } else {
                    HStack(spacing: 8) {
                        fanOutButtons(scopeLabel: scopeLabel)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("multiTVRoomControls")
    }

    @ViewBuilder
    private func fanOutButtons(scopeLabel: String) -> some View {
        fanOutButton(
            title: "Pause All",
            systemImage: "pause.fill",
            command: .pauseAll,
            tint: nil,
            scopeLabel: scopeLabel
        )
        fanOutButton(
            title: "Mute All",
            systemImage: "speaker.slash.fill",
            command: .muteAll,
            tint: nil,
            scopeLabel: scopeLabel
        )
        fanOutButton(
            title: "Stop All",
            systemImage: "stop.fill",
            command: .stopAll,
            tint: .red,
            scopeLabel: scopeLabel
        )
    }

    private func fanOutButton(
        title: String,
        systemImage: String,
        command: RoomFanOutCommand,
        tint: Color?,
        scopeLabel: String
    ) -> some View {
        Button {
            onRoomAction(command, selectedRoom)
        } label: {
            Label(title, systemImage: systemImage)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
        }
        .buttonStyle(.plain)
        .openScreenGlassSurface(in: Capsule(), tint: tint, interactive: true)
        .accessibilityIdentifier("multiTVFanOut_\(command.rawValue)")
        .accessibilityLabel("\(title) in \(scopeLabel)")
        .accessibilityHint("Sends \(title.lowercased()) independently to every available TV in \(scopeLabel)")
    }

    // MARK: - Empty State

    private var emptyStateCard: some View {
        ContentUnavailableView(
            "No TVs Available",
            systemImage: "tv.slash",
            description: Text("Open OpenScreen on your TVs on the same Wi-Fi network to switch or hand off playback.")
        )
        .padding(12)
        .openScreenGlassSurface(
            in: RoundedRectangle(cornerRadius: 20, style: .continuous),
            includeLegacyRim: true
        )
        .accessibilityIdentifier("multiTVEmptyState")
    }

    // MARK: - Formatting Helpers

    private func statusBadge(
        for endpoint: TVEndpointRecord,
        isActive: Bool,
        isStale: Bool,
        hasConflict: Bool
    ) -> (label: String, tint: Color?) {
        if isStale {
            return ("Offline", .secondary)
        }
        if !endpoint.isPaired {
            return ("Unpaired", .orange)
        }
        if hasConflict {
            return ("In Use", .orange)
        }
        switch endpoint.playbackSummary.phase {
        case .playing:
            return (isActive ? "Active · Playing" : "Playing", .green)
        case .paused:
            return (isActive ? "Active · Paused" : "Paused", .accentColor)
        case .loading:
            return ("Loading", .accentColor)
        case .disconnected:
            return ("Disconnected", .secondary)
        case .failed:
            return ("Error", .red)
        case .idle:
            return (isActive ? "Active" : "Ready", isActive ? .accentColor : nil)
        }
    }

    private func playbackDetailLine(_ summary: TVPlaybackSummary) -> String? {
        if summary.isPrivate {
            return "Private playback active on this TV"
        }
        guard let title = summary.title, !title.isEmpty else { return nil }
        if summary.positionSeconds > 0 {
            return "\(title) · \(formatTimestamp(summary.positionSeconds))"
        }
        return title
    }

    private func formatTimestamp(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded(.down))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%d:%02d", m, s)
    }

    private func handoffStageMessage(for phase: HandoffPhase, targetName: String) -> String {
        switch phase {
        case .preparing:
            return "Preparing handoff to \(targetName)…"
        case .transferring:
            return "Transferring playback to \(targetName)…"
        case .verifying:
            return "Verifying playback on \(targetName)…"
        case .idle, .completed, .failed:
            return ""
        }
    }

    private func errorSummary(_ error: MultiTVError) -> String {
        switch error {
        case .unknownTV:
            return "Selected TV is no longer available."
        case .staleTV:
            return "Selected TV is offline or unresponsive."
        case .unpairedTarget:
            return "Pair with the target TV before handing off playback."
        case .sameSourceAndTarget:
            return "Choose a different TV to hand off playback."
        case .privateMediaBlocked:
            return "Private playback cannot be handed off to another TV."
        case .capabilityUnsupported(_, let kind):
            return "Target TV does not support \(kind.rawValue.uppercased()) playback."
        case .controllerConflict:
            return "Target TV is currently controlled by another device."
        case .handoffAlreadyInProgress:
            return "A handoff is already in progress."
        case .invalidHandoffTransition:
            return "Handoff state changed unexpectedly."
        case .invalidPosition:
            return "Invalid playback timestamp for handoff."
        }
    }
}
