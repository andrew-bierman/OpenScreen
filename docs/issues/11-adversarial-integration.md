# Extend adversarial native integration coverage

Priority: before public beta. These are open audit test gaps, not evidence of implemented support.

- [x] Authenticate against the real ReceiverHost, expire its code, verify established control survives while new admissions fail, then rotate and reject the old PSK. Simulator evidence only.
- [ ] Drive NativeReceiverModel through discovery, pairing, cancellation, timeout, retry and stale status callbacks; transport-only tests bypass this UI model.
- [x] Send oversized, truncated and invalid packets over an authenticated live channel and assert cancellation with no packet delivered. Simulator evidence only; authenticated stalled-peer limits remain open.
- [x] Drive actual tvOS AVPlayer through broken/expired media; verify retry/removal, retained queue and advancing recovery playback.
- [ ] Add a media failure after readiness and authenticated stalled-peer resource limits. Existing immediate-failure tests do not prove these paths.
- [ ] Qualify an owned public HTTP source on the actual TV after the ATS bundle-policy regression.

Acceptance: each boundary has deterministic fixtures and observed negative/positive results; no assertion is weakened or skipped to obtain green status. Record simulator and hardware evidence separately.
