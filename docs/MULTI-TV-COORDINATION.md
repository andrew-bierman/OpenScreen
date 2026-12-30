# Multi-TV Fleet Coordination & Live Handoff

OpenScreen separates **tiled Multiview** (multiple streams rendered on a single Apple TV / Web Receiver screen) from **Multi-TV Fleet Coordination** (managing independent paired TVs across rooms with explicit target selection, live playback handoff, and room-group control fan-out).

## Design Principles & Explicit Boundaries

- **Independent session ownership**: Every TV endpoint runs its own authoritative receiver session (`ReceiverSessionAuthority`). Coordinating multiple TVs never merges their playback queues.
- **No implied AV synchronization**: Room-group actions (`pauseAll`, `muteAll`, `stopAll`) send independent control commands to each eligible TV. OpenScreen never implies frame-accurate or clock-synchronized audio/video across screens.
- **No hosted relay**: Handoff transfers public network media descriptors directly between locally paired endpoints over LAN.
- **Strict privacy isolation**: Private media (`MediaCandidate.isPrivate == true` or `TVPlaybackSummary.isPrivate == true`) is never handed off across TVs and is scrubbed immediately when switching away from a TV, revoking trust, evicting an expired TV, or issuing `stopAll`.
- **Zero secret leakage**: `TVEndpointRecord`, `TVPlaybackSummary`, and `HandoffPlan` redact private titles and raw signed URLs (`SafeURL.display(_:)`) in `description` and `debugDescription`.

## Architecture

| Module | Responsibility |
| --- | --- |
| `Sources/CastCore/TVHandoffState.swift` | Immutable `Sendable` models (`TVEndpointRecord`, `TVPlaybackSummary`, `HandoffPlan`, `HandoffPhase`, `RoomFanOutCommand`, `RoomFanOutPlan`, `MultiTVError`, `MultiTVEvent`). |
| `Sources/CastCore/MultiTVCoordinator.swift` | Deterministic registry, heartbeat staleness/expiry eviction, active-TV switching with private cleanup, live handoff state machine, controller-conflict guard, and room fan-out planner. |
| `Apps/iOS/Receiver/MultiTVSwitcherView.swift` | iOS/iPadOS Liquid Glass switcher component (`OpenScreenGlassContainer` / `.openScreenGlassSurface`) with live status pills, 1-tap switch, "Hand off playback", and room controls. |

## Handoff State Machine

```mermaid
stateDiagram-v2
    [*] --> idle
    idle --> preparing : beginHandoff(plan)
    preparing --> transferring : advanceHandoffToTransferring()
    transferring --> verifying : advanceHandoffToVerifying()
    verifying --> completed : completeHandoff()
    preparing --> failed : failHandoff(error)
    transferring --> failed : failHandoff(error)
    verifying --> failed : failHandoff(error)
    completed --> idle : resetHandoff()
    failed --> idle : resetHandoff()
```

## Live Handoff & Private Cleanup Sequence

```mermaid
sequenceDiagram
    participant User
    participant Switcher as MultiTVSwitcherView
    participant Coord as MultiTVCoordinator
    participant SourceTV as Living Room TV
    participant TargetTV as Den TV

    User->>Switcher: Tap "Hand off playback"
    Switcher->>Coord: planHandoff(from: SourceTV, to: TargetTV, media, pos)
    Note over Coord: Rejects if media.isPrivate, target stale/unpaired,<br/>capability unsupported, or controller conflict
    Coord-->>Switcher: HandoffPlan
    Switcher->>Coord: beginHandoff(plan) -> preparing
    Switcher->>TargetTV: Load public media at resumePositionSeconds
    Switcher->>Coord: advanceHandoffToTransferring() -> transferring
    TargetTV-->>Switcher: Playback verified at target timestamp
    Switcher->>Coord: advanceHandoffToVerifying() -> verifying
    Switcher->>SourceTV: Stop source playback
    Switcher->>Coord: completeHandoff() -> completed (activeTVID = TargetTV)
```

## Privacy & Security Invariants

1. **Private Handoff Blocking**: `planHandoff` and `beginHandoff` throw `MultiTVError.privateMediaBlocked` whenever either the candidate or the source TV's playback summary is marked `isPrivate`.
2. **Automatic Scrubbing on Switch / Revoke / Expiry / Stop**: Leaving a TV with active private playback emits `MultiTVEvent.privateMediaCleared(tvID:)` and replaces its summary via `redactedForPrivateClear()`.
3. **Controller Conflict Protection**: Switching, handing off to, or fanning out commands to a TV owned by another `ControllerID` is rejected with `MultiTVError.controllerConflict` unless the user triggers an explicit `forceTakeover: true`.
4. **Heartbeat Staleness & Expiry**: Endpoints that stop heartbeating past `staleThreshold` (default 15s) are marked offline and skipped by switches, handoffs, and fan-outs; endpoints exceeding `expiryThreshold` (default 60s) are evicted cleanly via `pruneExpired(at:)`.

## UX & Accessibility Guidelines (`MultiTVSwitcherView`)

- **Liquid Glass**: Wraps sibling controls in `OpenScreenGlassContainer` and applies `.openScreenGlassSurface(...)` so iOS 26+ renders native Liquid Glass, iOS 18–25 falls back cleanly to `.ultraThinMaterial`, and Reduce Transparency switches to high-contrast opaque fills.
- **Reduce Motion**: Honors `@Environment(\.accessibilityReduceMotion)` by disabling layout transition animations when enabled.
- **Dynamic Type**: Reflows header rows, TV card badges, action bars, and room controls vertically whenever `dynamicTypeSize.isAccessibilitySize` is active.
- **VoiceOver**: Exposes explicit `.accessibilityLabel`, `.accessibilityHint`, `.accessibilityIdentifier`, and `.isSelected` / `.isHeader` traits across all TV cards, filter pills, handoff buttons, and room controls.
