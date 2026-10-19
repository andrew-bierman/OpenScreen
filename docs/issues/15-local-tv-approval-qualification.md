# Qualify nearby-TV approval and discovery

Status: open. Production UI implements nearby selection, TV approval and remembered certificate trust; complete cross-device qualification is blocked.

## Observed blocker

The tvOS 26.5 simulator binds a mutual-TLS listener but its V2 Bonjour advertisement is not visible to the production iOS sender or host DNS-SD browser. The equivalent app-hosted iOS server advertises successfully and its actual Bonjour sender test passes. macOS Local Network settings show Xcode enabled and no OpenScreen/Simulator entry; no denied permission was established as the cause. On 2026-10-19, host mDNSResponder logs narrowed the failure: DNSServiceRegister from OpenScreenTV was followed by local-network policy `pending` and a local-network alert request. A fresh launch reproduced the host-side pending state, but no actionable prompt was found. Apple TN3179 says tvOS does not implement Local Network privacy and simulator privacy behavior is unsupported; do not assume a tvOS permission grant is the fix. No permission/settings changes were made. This does not establish denial, a TLS defect, or a universal simulator limitation. The authorized physical Apple TV is currently unavailable to Xcode.

Do not substitute a manually entered address or secret as the ordinary user flow. The DEBUG localhost port exists solely to isolate UI approval/playback tests; it does not resolve discovery.

## Acceptance

- [ ] Diagnose registration events, simulator limitations and real-device behavior; retain generic recovery messages without logging credentials or media URLs.
- [ ] Fresh production iPhone/iPad or simulator selects the actual discovered Apple TV, explicitly approves there, then plays an owned fixture.
- [ ] Relaunch both apps and recover receiver status/queue without autoplay or a second approval.
- [ ] Decline, timeout and network loss recover cleanly; changed identity requires explicit re-pairing.
- [ ] With two approved phones and active queue/Multiview, revoke one: its channel closes and requires fresh approval; other control and receiver-owned playback/queue/player identity continue.
- [ ] Exercise scripted malformed TV responses and sender Keychain write failures without persisting unaccepted trust or enabling controls.
- [ ] Preserve initial Decline focus, meaningful idle state, individual Forget and accessible phone/TV controls.

Evidence and exact local result identifiers live in ../VERIFICATION.md; do not close this issue using historical PSK hardware results or localhost UI evidence.
