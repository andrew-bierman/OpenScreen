# DLNA / UPnP AVTransport Protocol & Cast Destination Router

OpenScreen implements pure Swift 6 protocol and destination-routing engines in `CastCore` (`DLNAProtocol.swift` and `CastDestinationRouter.swift`) with strict local-network SSRF guards, XML/DIDL-Lite sanitization, and deterministic privacy-first destination scoring.

## Architecture

```mermaid
flowchart LR
    MC[MediaCandidate] --> Router[CastDestinationRouter]
    Pref[CastRoutingPreferences] --> Router
    Profs[CastDestinationProfile list] --> Router
    Router --> Decision[CastRoutingDecision]
    Decision -->|OpenScreen TV / AirPlay| Apple[Native Apple Playback]
    Decision -->|Web Receiver / Cast| Web[Web / Cast Receiver]
    Decision -->|DLNA / UPnP| DLNA[DLNAProtocol SOAP Builder]
    DLNA -->|RFC1918 / .local / ULA Guard| TV[LAN DLNA Renderer]
```

## UPnP AVTransport:1 SOAP Specification

All SOAP requests built by `DLNAProtocol` target `urn:schemas-upnp-org:service:AVTransport:1` (`Content-Type: text/xml; charset="utf-8"` and `SOAPACTION` header):

| Action | Parameters | Notes |
| --- | --- | --- |
| `SetAVTransportURI` | `InstanceID`, `CurrentURI`, `CurrentURIMetaData` | Double-escapes DIDL-Lite metadata; rejects `candidate.isPrivate == true` by default. |
| `Play` | `InstanceID`, `Speed` | Default speed `"1"`. |
| `Pause` / `Stop` | `InstanceID` | Stops/pauses LAN renderer transport. |
| `Seek` | `InstanceID`, `Unit=REL_TIME`, `Target=HH:MM:SS` | Bounds seek target to `00:00:00...99:59:59`. |
| `GetPositionInfo` | `InstanceID` | Parsed into `DLNAPositionInfo` (`TrackDuration`, `RelTime`, `TrackURI`). |
| `GetTransportInfo` | `InstanceID` | Parsed into `DLNATransportInfo` (`PLAYING`, `PAUSED_PLAYBACK`, `STOPPED`, `TRANSITIONING`, `NO_MEDIA_PRESENT`). |

### Security & Escaping Boundaries

1. **Control-URL SSRF Guard (`DLNAProtocol.isAllowedControlURL`)**:
   - Allows only `http`/`https` without embedded credentials pointing to RFC 1918 IPv4 (`10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16`), link-local IPv4 (`169.254.0.0/16` **excluding** cloud metadata `169.254.169.254`), link-local/ULA IPv6 (`fe80::/10`, `fc00::/7`), or `.local` mDNS hostnames.
   - Blocks loopback (`127.0.0.0/8`, `::1`, `localhost`), legacy integer IP encodings, public IPs, and public DNS names.
2. **XML / DIDL-Lite Sanitization**:
   - Strips XML 1.0 illegal control scalars (`< 0x20` except `\t`/`\n`/`\r`, `0x7F`, `0xFFFE`, `0xFFFF`).
   - Escapes `&`, `<`, `>`, `"`, `'` before embedding titles/URLs in DIDL-Lite and again inside `<CurrentURIMetaData>`.
   - Rejects SOAP responses containing `<!DOCTYPE` declarations or exceeding 512 KiB.
3. **Privacy Redaction**:
   - `DLNASOAPRequest.description` / `debugDescription` redact URLs via `SafeURL.display(_:)` so signed query tokens never leak into logs.

## Privacy & Capability Routing Decision Matrix

| Destination | HLS | Progressive | DASH | Subtitles | Multiview | Private Session Default |
| --- | --- | --- | --- | --- | --- | --- |
| **OpenScreen TV** | Yes | Yes | No | Yes | Yes | **Allowed** (authenticated TLS) |
| **AirPlay** | Yes | Yes | No | Yes | No | **Allowed** (local encrypted) |
| **Web Receiver** | Yes | Yes | Yes | Yes | Yes | **Allowed** (local encrypted session) |
| **Google Cast** | Yes | Yes | Yes | Yes | No | **Isolated / Blocked** (cloud-backed) |
| **Samsung TV** | Yes | Yes | Yes | Limited | No | Allowed if TLS-encrypted |
| **Roku** | Yes | Yes | Yes | Yes | No | **Isolated / Blocked** (unencrypted LAN ECP) |
| **DLNA / UPnP** | Limited | Yes | No | No | No | **Isolated / Blocked** (unencrypted LAN SOAP) |

`BrowserMediaView` live-wires `CastDestinationRouter.route(candidate:)` on every detected stream row so users see the top-ranked destination and private-session isolation guidance inline before casting.
