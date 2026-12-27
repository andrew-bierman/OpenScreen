---
title: "OpenScreen: A Real TV Remote, Honest Controls and Proof - Plan"
type: feat
date: 2026-12-25
artifact_contract: ce-unified-plan/v1
product_contract_source: ce-plan-bootstrap
execution: code
---

# OpenScreen: A Real TV Remote, Honest Controls and Proof - Plan

## Goal Capsule

- **Objective:** A person can run everything playing on their Apple TV from their phone, the phone says what each control did, and one tap never loses saved data.
- **Means:** Advertise a size-bounded queue in the receiver protocol (KTD1, KTD2), rebuild the phone's TV panel on it (KTD4), and prove it on paired simulators, iPad and a small iPhone (KTD6).
- **Authority hierarchy:** Requirements R1-R17 win on behavior, KTD1-KTD6 on mechanism.
- **Stop conditions:** Stop and report if a change needs signing, App Store Connect or a physical device, if an app from today's `main` could no longer pair with or control its counterpart, or if a fix would discard saved bookmarks, history or trust.
- **Execution profile:** Four stacked PRs. PR1 comes first because it lets stacked PRs run the full suite.
- **Finisher:** `ce-work` implements and runs `ce-code-review` on each PR until review and checks are clean, then leaves every PR open for the owner. Do not merge: a merge to `main` that touches `Apps/`, `Sources/`, `scripts/` or `project.yml` starts a TestFlight upload.

---

## Product Contract

### Summary

The phone's TV panel becomes a remote with a clock, queue, subtitles and Stop.
The TV queue stops stalling, the browser confirms and asks before deleting, and CI covers iPad, a small iPhone and the whole phone-to-TV journey.

### Problem Frame

Everything below was read at `49f12f4`, the head of `main`.

- `NativeReceiverView` shows a queue count and the current title, with no list and no Stop, although `ReceiverCommand.stop` exists. Its slider binds `seekPosition`, which never follows playback, and shows no time.
- `ReceiverHost.finishQueueItem` ignores an item it has already seen end, so a video added before a replay ends never starts. One added after the end does not start either.
- "Add to Queue" in `BrowserMediaView` gives no sign that it worked. "Clear History" and the TV's "Forget all phones" act on one press.
- `BrowserTab` attaches every subtitle track to every source on the page, even from a different frame, and the first is chosen automatically.
- Leaving the app ends private playback, but `AppView` keeps the empty player sheet open, and that sheet has no cover in the app switcher.
- `RegularWidthUITests` always skips, because no workflow runs an iPad. `testDiscoverAndPlayFixture` passes when a title bar appears, without playback. `CoordinatedPlaybackUITests` stops at play, pause and resume.

### Requirements

**TV remote**

- R1. The connected phone shows the TV's queue in order with the current video marked. The person can jump to or remove any listed item.
- R2. The remote shows elapsed and total time that follow playback. It has back 10 seconds, play or pause, forward 30 seconds and next. VoiceOver speaks times as durations.
- R3. The person can choose or turn off subtitles for the current TV video from the phone.
- R4. The person can stop TV playback from the phone, after a confirmation that says the queue will be cleared.
- R5. A phone and TV on different app versions still connect, and each hides controls the other cannot handle.
- R6. A phone that does not own the session never receives private titles or subtitle labels.

**TV playback**

- R7. When the current item ends and another follows, the TV plays it, including after a replay and when the next item is added after the end.

**Browser and queue on the phone**

- R8. After "Add to Queue", the button reads "In Queue" and VoiceOver announces it. Removing or finishing the item restores the button.
- R9. The phone's queue marks the current video visibly and to VoiceOver, with no swipe instructions.
- R10. Clearing history, forgetting one phone and forgetting all phones each ask first and name what will be lost.
- R11. On a 375 point wide iPhone the address field is at least 200 points wide. Its prompt describes only what it does, and a page that finishes loading never replaces text being typed.
- R12. Subtitles attach only to sources found in the same frame. A page's own captions keep working.
- R13. Private playback is covered whenever the app is not active, and leaving the app ends it, closes the player and keeps normal tabs.

**Proof**

- R14. Every PR, stacked or not, runs the E2E workflow.
- R15. The iPad suite and a small-iPhone check run in CI, and a skip fails the run.
- R16. The phone playback test fails unless the video advances.
- R17. One two-simulator journey covers approval, playback, seek, queue, Multiview, stop, reconnect, forget and decline.

### Key Decisions

- **Make the TV panel a full remote. (planner's proposal)** The roadmap leaves TV subtitle choice open and the TV already owns a queue, so this builds on what exists. Governs R1-R6.

### Key Flows

- F1. Run the evening from the sofa
  - **Trigger:** The person opens "TV controls" while the TV plays.
  - **Steps:** They drag the clock; they tap the third video, the TV plays it and the marker moves; they remove the second; they turn subtitles off; they press Stop and confirm.
  - **Covered by:** R1, R2, R3, R4

### Acceptance Examples

- AE1. Covers R1. Given items A, B and C with C playing, tapping A plays A and leaves all three queued. Removing B while A plays does not interrupt A.
- AE2. Covers R2. Given a two-minute video at 0:30, forward 30 seconds shows about 1:00. A drag does not jump back while the next status is on its way.
- AE3. Covers R5. Given a TV that sends no queue, the phone shows today's Next, Retry and Remove buttons and never sends a new command.
- AE4. Covers R7. Given the only item has ended, replaying it, adding a second and letting the first end again plays the second.
- AE5. Covers R12. Given a page video with no captions and an embedded frame whose video has them, playing the page video shows no subtitles and playing the framed one does.
- AE6. Covers R13. Given a private video playing and one normal tab, pressing Home and returning shows no player and no Now Playing button, and both tabs remain.

### Scope Boundaries

- Issue #15: App Store Connect, signing and the physical hardware pass belong to the owner, as do the release and TestFlight workflows.
- Open PR #92, `fix/opus-openscreen-audit`: hidden Multiview audio, cleanup when the receiver server stops, and manifest fetching. It edits `ReceiverHost.swift`, `ReceiverApprovalServer.swift`, `PlaybackController.swift`, `HLSManifestFetch.swift` and their tests. Build on it.
- Changes to pairing, approval or connection admission.
- Reordering the TV queue, other TV families, embedded subtitles.

---

## Planning Contract

### Key Technical Decisions

- KTD1. **Advertise before use.** `SecureReceiverChannel` closes the connection when a packet does not decode, so an unknown command would disconnect an older TV. Add an optional `queue` to `ReceiverStatus`. Its presence tells the phone that the TV accepts `playItem(UUID)`, `removeItem(UUID)` and `selectSubtitle(Int?)`, and the phone sends those only then. Older phones ignore the extra status keys. `multiviewLimit` is the pattern.
- KTD2. **Bound the queue report.** A frame holds 16,384 bytes, and a status that does not fit closes the channel. Report at most 25 entries around the current item, each with an ID and a title cut to 80 characters, plus the index of the first. Measure the encoded packet and drop the farthest entries until it fits.
- KTD3. **Queue item IDs live in `ReceiverSessionAuthority`.** Move `ReceiverHost.queueItemIDs` there, so jump and remove are ordinary mutations with the existing owner and revision checks. An ID survives retry and dies with its item. Subtitle choice stays in the host and resets to today's default, the first track, on every load.
- KTD4. **Scrubbing is a small value type in `CastCore`.** `RemoteSeekState` takes status positions, drag changes and release. It holds the dragged value until a status arrives within 2 seconds of the target or 3 seconds pass. The view stays a plain `Slider`.
- KTD5. **Subtitle ownership uses WebKit's frame, not the page's word.** Key candidates and tracks by `message.frameInfo`: main frame or not, security origin and request URL. A source seen in several frames gets the tracks of each.
- KTD6. **One E2E script, two lanes.** `scripts/e2e --lane core` is today's run and keeps the required check name `e2e`. `--lane layouts` runs `RegularWidthUITests` on an iPad and the address field test on the smallest iPhone, in a separate job. Without a flag it runs both. Put the lane plan in a pure function behind a `main` guard, so Linux can test it.

### Assumptions

- Hosted macOS images include an iPad simulator and at least one of iPhone SE (3rd generation), iPhone 13 mini or iPhone 16e. Take the first that `simctl list runtimes -j` lists as supported.
- The builder has no Xcode, so hosted jobs prove every Swift change.

### Open Questions

- Deferred: should the address field also search the web? `Research/flow-research.md` calls that a privacy decision, but today's prompt promises search and nothing searches. Default: no search, and an honest prompt (U5).
- Deferred: should Disconnect also stop the TV? Default: no, as `docs/ARCHITECTURE.md` describes.

### Risks & Dependencies

| Risk | Mitigation |
| --- | --- |
| PR #92 is still open or changes in review | Base PR1 on its branch if unmerged, otherwise on `main`; rebase the stack when it moves |
| Hosted Apple runs take 20-60 minutes each and queue | Run Linux checks first, push once per finished PR, read the result bundle before any rerun |
| The longer journey exceeds the 35 minute job limit | Recent runs take 21-31 minutes, so raise it to 50 |

### Sources

- `AGENTS.md`: native SwiftUI and evidence rules.
- `.github/workflows/e2e.yml` limits `pull_request` to `branches: [main]`.

---

## Implementation Units

Bare file names are unique in the repository.

### PR1: Proof on every PR

Waits on: nothing. See the first risk for its base branch.

### U1. E2E lanes for stacked PRs, iPad and small iPhone

- **Goal:** Stacked PRs get the same proof as a PR to `main`, on more shapes.
- **Requirements:** R14, R15
- **Dependencies:** none
- **Files:** `.github/workflows/e2e.yml`, `scripts/e2e`, new `Tests/Fixtures/test_e2e_plan.py`, `docs/VERIFICATION.md`
- **Approach:** Per KTD6. Remove the `branches` filter from `pull_request` only. Keep the fork and private-repository conditions, and the zero-skip, exact-count check.
- **Test scenarios:** The core plan names today's suites with the same counts; the layouts plan expects two iPad tests; device choice takes the first supported model and fails clearly when there is none.
- **Verification:** `layouts` reports 2 iPad passes and no skip.

### U2. Phone playback and private sessions

- **Goal:** The playback test proves playback, and private video leaves nothing behind.
- **Requirements:** R13, R16
- **Dependencies:** U1
- **Files:** `AppView.swift`, `PlaybackView.swift`, `BrowserUITests.swift`
- **Approach:** Expose the local player's position as a Debug-only accessibility value, as `receiverStatus` does. Cover `PlaybackView` when the scene is not active and its queue holds a private item, as `NativeReceiverView` does. On background, close the player sheet if that emptied the queue.
- **Test scenarios:** `testDiscoverAndPlayFixture` uses the two-minute `/long` page and requires the position to grow by a second; AE6 through a real Home press; the same journey with normal playback keeps its queue.
- **Verification:** AE6 fails with the `AppView` background handler disabled by hand.

### PR2: Honest browser and queue controls

Waits on: PR1 to be green. Stack on its branch.

### U3. Queue feedback and a marked current item

- **Goal:** People can tell what is queued and what is playing.
- **Requirements:** R8, R9
- **Dependencies:** U2
- **Files:** `BrowserMediaView.swift`, `BrowserView.swift`, `AppView.swift`, `PlaybackView.swift`, `BrowserUITests.swift`
- **Approach:** Pass a queued check down from the one `PlaybackController`; keep no second list. Show a disabled "In Queue" with a checkmark. Mark the current row with an icon, the selected trait and "Now playing" in its label, and offer removal as a VoiceOver action.
- **Test scenarios:** Add shows "In Queue" and a count of 1; removing the item brings "Add to Queue" back; only the first row is selected. Update `testQueueDeduplicatesAndStopClearsPlayer` for the new label.
- **Verification:** Screenshots show both states.

### U4. Ask before clearing history or forgetting phones

- **Goal:** One press never destroys saved data or trust.
- **Requirements:** R10
- **Dependencies:** none
- **Files:** `BrowserLibraryView.swift`, `OpenScreenTVApp.swift`, `BrowserUITests.swift`, `MultiviewUITests.swift`
- **Approach:** Use `confirmationDialog`, as "Forget this TV?" does. State the number of history entries and that bookmarks stay, or name the phone and say it must be approved again. On the TV, attach the dialog outside the `Menu`.
- **Test scenarios:** Cancel keeps every history row; confirm clears them and the bookmark stays; on the TV, Cancel keeps the phone connected and Forget disconnects it with playback still running.
- **Verification:** No button calls `clearHistory`, `forgetPhone` or `forgetAllPhones` directly.

### U5. An address field that fits and keeps your text

- **Goal:** R11 holds on the smallest supported phone.
- **Requirements:** R11, R15
- **Dependencies:** U1
- **Files:** `BrowserPageView.swift`, `BrowserTab.swift`, `BrowserUITests.swift`, `scripts/serve-fixtures.py`, `scripts/e2e`
- **Approach:** Add the width test first and read the measured value. If it is under 200 points, move Reload and Stop inside the field's trailing edge, where Clear replaces them while editing. Prompt: "Enter website address". Input with spaces gets a message asking for an address such as example.com. Tell the tab when its address is being edited, so `didFinish` leaves the text alone. Add a slow page fixture.
- **Test scenarios:** `testAddressFieldHasRoomForAnAddress`, normal and private, joins the layouts lane; text typed while the slow page finishes survives; "cat videos" shows the message and keeps the text.
- **Verification:** The PR states both widths.

### U6. Subtitles stay with their own video

- **Goal:** AE5 holds, with a first end-to-end caption test.
- **Requirements:** R12
- **Dependencies:** none
- **Files:** `BrowserTab.swift`, `scripts/serve-fixtures.py`, new `Fixtures/media/captions-en.vtt` and `captions-es.vtt`, `test_discovery_corpus.py`, `BrowserIntegrationTests.swift`, `BrowserUITests.swift`
- **Approach:** Per KTD5. Rebuild a source's subtitles from its frames, so arrival order does not matter. Fixture pages: a video with two tracks, and a plain video beside a frame with its own captioned video.
- **Test scenarios:** Both pages, with tracks arriving before and after sources; the same source in two frames; playing the captioned page shows fixture text in `localSubtitleOverlay`, and "Off" removes it.
- **Verification:** `testCrossOriginFrameAndNavigationScope` passes unchanged.

### PR3: A TV that reports and continues its queue

Waits on: PR2 to be green. Stack on its branch.

### U7. Continue after a replay or a late addition

- **Goal:** The TV queue never stalls with a video waiting.
- **Requirements:** R7
- **Dependencies:** the code in PR #92
- **Files:** `ReceiverHost.swift`, `ReceiverHostTests.swift`, `MultiviewTests.swift`
- **Approach:** Remove `endedItem`. Loading replaces the player item, so the check against `player.currentItem` already rejects stale ends, and `.next` on the last item changes nothing. After an applied `enqueue` outside Multiview, advance when the current item has ended.
- **Test scenarios:** AE4 with real fixture playback; an addition after the end starts at once; an item added during Multiview after the first had ended plays on exit; an addition never skips an unfinished item.
- **Verification:** `testEndNotificationAdvancesOnceAndStaleEndCannotSkip` passes unchanged.

### U8. Jump, remove and subtitle commands

- **Goal:** The TV accepts the new commands under today's ownership rules.
- **Requirements:** R1, R3, R5
- **Dependencies:** U7
- **Files:** `ReceiverCommand.swift`, `SessionReconciliation.swift`, `ReceiverHost.swift` and their three test files
- **Approach:** Per KTD3. Removing an item before the current one shifts `playbackIndex` without reloading; removing the current one behaves like `removeCurrent`. In Multiview, all three are acknowledged without applying, like `next`. An unknown ID is a no-op, because the item may just have gone.
- **Test scenarios:** AE1 in `CastCore` and on the host; jumping to the current item does not restart it; stale revision and wrong owner are rejected; new commands survive encode and decode; a subtitle index out of range is refused; choosing the second track changes the overlay, and the next video starts on its own default.
- **Verification:** `testRetryPreservesIdentityAndRemovalChangesCurrentItem` passes unchanged.

### U9. Report the queue within one frame

- **Goal:** The phone can draw the queue without risking the connection.
- **Requirements:** R1, R3, R5, R6
- **Dependencies:** U8
- **Files:** `ReceiverWire.swift`, `ReceiverHost.swift`, `ReceiverHostTests.swift`, `ReceiverTransportTests.swift`, `docs/ARCHITECTURE.md`
- **Approach:** Per KTD1 and KTD2. Add subtitle labels, languages and the selected index for the current item. Apply the redaction in `status(viewer:)` to every new field, and measure the packet with its session response attached.
- **Test scenarios:** 100 items with 2,048 byte titles, four tiles and 16 tracks fit one frame and cross the real loopback channel; the window follows the current item to either end; the owner sees private titles while a second phone sees "Private source" and no labels.
- **Verification:** A maximum-size status keeps the channel open, and `queueCount` is still the true total.

### PR4: The remote on the phone

Waits on: PR3 to be green. Stack on its branch.

### U10. Rebuild the TV panel as a remote

- **Goal:** F1 works as written.
- **Requirements:** R1, R2, R3, R4, R5
- **Dependencies:** U9
- **Files:** `NativeReceiverView.swift`, `NativeReceiverModel.swift`, new `Apps/iOS/Receiver/TVNowPlayingSection.swift` and `TVQueueSection.swift`, new `Sources/CastCore/RemoteSeekState.swift` and `Tests/CastCoreTests/RemoteSeekStateTests.swift`, `NativeReceiverModelTests.swift`
- **Approach:** Per KTD1 and KTD4. Order: status, take-over notice, now playing, queue, selected source, Multiview, connection. Use native `Form` sections, with `.borderless` buttons where several share a row. Number the rows, since videos from one page share a title, and say how many lie outside the window. In Multiview, disable the queue and say why. Keep the `receiverStatus` identifier and value.
- **Test scenarios:** AE2 and the 3 second timeout; skip clamps at both ends; a live stream shows no clock; AE3 against a test receiver that sends no queue; two quick jumps go out in order; Stop is sent only after confirming.
- **Verification:** Screenshots cover largest text, dark mode and the iPad column.

### U11. The whole journey on two simulators

- **Goal:** Real pairing, sockets and playback, start to finish.
- **Requirements:** R17
- **Dependencies:** U10
- **Files:** `CoordinatedPlaybackUITests.swift`, `MultiviewUITests.swift`, `scripts/serve-fixtures.py`, `scripts/test-coordinated-playback.sh`, `.github/workflows/coordinated-playback.yml`, `docs/VERIFICATION.md`
- **Approach:** Extend the existing pair of tests, with a page of three long videos, the first captioned. The script starts the phone once the TV log mentions "Allow". The TV test allows the first request, then waits for a second, which appears only after the phone forgets the TV, and declines it. Today's end signal, "Connected" disappearing, would fire at the mid-journey disconnect.
- **Test scenarios, in order:** Approve and see no autoplay; play, pause, resume; skip forward and see the clock move; switch subtitles; add two more and jump to the third; remove the second while the third plays; add a view, exit Multiview and see the queue resume; Stop and see an empty queue; disconnect and reconnect with no TV prompt; forget, reconnect, and see the decline message.
- **Verification:** Both result bundles report exactly one passed test and no skip.

---

## Verification Contract

| Check | Command | Where |
| --- | --- | --- |
| Discovery script | `node --test Tests/Discovery/*.test.mjs` | Linux |
| Fixtures and scripts | `python3 -m unittest discover -s Tests/Fixtures -v` | Linux |
| Shared core | `swift test --scratch-path .build` | `core` job |
| Full suites | schemes in `ci.yml` | `apple` job |
| Journeys | `python3 scripts/e2e --lane core` | `e2e` job |
| iPad, small iPhone | `python3 scripts/e2e --lane layouts` | `layouts` job |
| Phone to TV | `scripts/test-coordinated-playback.sh` | `playback` job |

A skipped job or test is not evidence. Record the tested SHA and run link in each PR. Simulator results close no hardware gate.

### Polish checklist

- TV panel, media list, player and library on a 375 point iPhone, a Pro Max in both orientations and an iPad, light and dark, nothing clipped at the largest text size.
- Deliberate TV panel copy for idle, loading, buffering, ended, failed, live and disconnected.
- Long, emoji and right-to-left titles keep controls on the row.
- Icon-only buttons have labels and 44 point targets. TV dialogs focus the safe choice.

## Definition of Done

- R1-R17 are met, and AE1-AE6 each have a named automated test.
- Four open, unmerged PRs, each with a completed `ce-code-review`, no unresolved P0-P2 finding or thread, and green checks on its head.
- `docs/COMPATIBILITY.md` and `docs/ROADMAP.md` describe the remote and TV subtitle choice.
- No abandoned attempts or unused code remain in the diffs.
- The final report gives the merge order, says that merging starts a TestFlight upload, and lists issue #15 and both open questions for the owner.
