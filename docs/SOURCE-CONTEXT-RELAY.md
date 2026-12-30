# Source-Context HTTP Relay Policy, HLS Rewriter & Ephemeral Token Signer

This document defines the architecture, threat model, header-forwarding rules, HLS playlist rewrite contract, and operational trade-offs for OpenScreen's optional **local-first Source-Context HTTP Relay** (implemented in `CastCore`: `SourceContextPolicy.swift`, `HLSPlaylistRewriter.swift`, `RelayTokenSigner.swift`).

## Architecture

```mermaid
sequenceDiagram
    participant TV as Paired TV Receiver
    participant Relay as Local Phone Relay (127.0.0.1 / LAN)
    participant Signer as RelayTokenSigner (HMAC-SHA256)
    participant Policy as SourceContextPolicy
    participant Origin as Upstream Media Origin

    TV->>Relay: GET /relay?u=<encoded-url>&t=<ephemeral-token>
    Relay->>Signer: verify(token, sessionID, targetURL, isPrivate)
    Signer-->>Relay: RelayTokenClaims (constant-time HMAC OK)
    Relay->>Policy: sanitize(rawHeaders, targetURL, pageOriginURL)
    Policy-->>Relay: SourceContextHeaders (same-origin auth only)
    Relay->>Origin: HTTP GET with sanitized headers
    Origin-->>Relay: 200 OK (M3U8 or media segment)
    alt M3U8 Playlist (<= 2 MiB)
        Relay->>Signer: mint per-URI ephemeral tokens
        Relay-->>TV: Rewritten M3U8 via HLSPlaylistRewriter
    else Media Segment / Key
        Relay-->>TV: Streamed bytes (no disk persistence)
    end
```

## Threat Model & Security Boundaries

1. **No Blanket Credential Export**:
   - TV receivers NEVER receive raw browser `Cookie` or `Authorization` headers.
   - `SourceContextPolicy` strips `Cookie` and `Authorization` by default (`allowSameOriginAuth == false`) and even when opted in, restricts them strictly to exact `(scheme, host, port)` matches against the originating page.
   - Cross-origin redirects or HTTPS-to-HTTP downgrades unconditionally strip `Cookie` and `Authorization` and remove query strings from `Referer`.
2. **Private-Tab Isolation**:
   - `SourceContextPolicy.sanitize` rejects any mismatch between `sessionIsPrivate` and `sourceIsPrivate`.
   - `RelayTokenSigner` binds `isPrivate` inside the signed token claims so a private token cannot be replayed in a non-private session.
   - Tokens, cookies, signed URLs, and keys live purely in memory and are redacted in `description` / `debugDescription`.
3. **Playlist Injection & SSRF Prevention**:
   - `HLSPlaylistRewriter` caps playlist input at 2 MiB and validates every resolved variant, segment, `#EXT-X-KEY`, `#EXT-X-MAP`, `#EXT-X-MEDIA`, `#EXT-X-I-FRAME-STREAM-INF`, `#EXT-X-PART`, and `#EXT-X-PRELOAD-HINT` URI with `SafeURL.isNetworkMedia`.
   - Non-network schemes (`file:`, `javascript:`, `data:`), embedded URL credentials, and ASCII control characters are rejected immediately.
4. **Instant Revocation**:
   - Calling `RelayTokenSigner.rotateKey()` swaps the ephemeral session key ID and 256-bit key, invalidating every previously minted token in O(1).

## Header Forwarding Table

| Header | Forwarded Same-Origin | Forwarded Cross-Origin | Notes |
| --- | --- | --- | --- |
| `Referer` | Yes | Origin + path only (stripped on HTTPS -> HTTP) | Must pass `SafeURL.isNetworkMedia` |
| `Origin`, `User-Agent`, `Range`, `Accept`, `Accept-Language` | Yes | Yes | CRLF/control characters rejected; <= 4 KiB |
| `Cookie`, `Authorization` | Opt-in only (`allowSameOriginAuth: true`) | **Never** (stripped on redirect) | Redacted from all logs & descriptions |
| All other headers | **Dropped** | **Dropped** | Strict allowlist prevents header smuggling |

## Operational Trade-Offs (Local Phone Relay vs. Self-Hosted / Cloud)

- **iOS Background Execution Limits**: Local LAN relaying from an iOS sender works smoothly while the app is foregrounded or holding an active audio/AirPlay background session, but iOS suspends idle background sockets once playback hands off exclusively to a remote TV.
- **Bandwidth & Cost**:
  - Direct TV-to-origin streaming (OpenScreen's default) costs **$0** and consumes **1×** LAN/WAN bandwidth.
  - Local phone relaying consumes **2×** local Wi-Fi airtime (origin -> phone -> TV) at **$0** cloud egress.
  - A cloud relay at 8 Mbps (~3.6 GB/hour per stream) incurs substantial egress costs and centralizes user viewing traffic; OpenScreen intentionally avoids hosted relays by default and documents self-hosted LAN relays only for user-owned deployments.
