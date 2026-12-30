import Foundation
import Testing
@testable import CastCore

@Suite("DLNAProtocol and CastDestinationRouter")
struct DLNAAndRouterTests {
    // MARK: - DLNAProtocol SSRF & Privacy Guards

    @Test("Control URL guard permits RFC1918, .local, and ULA/link-local IPv6 while blocking SSRF targets")
    func controlURLSSRFGuard() {
        let allowed = [
            "http://192.168.1.42:1400/AVTransport/control",
            "http://10.0.0.15:8200/ctl/AVTransport",
            "http://172.20.10.2:49152/upnp/control/AVTransport1",
            "http://169.254.12.34:8080/control",
            "http://living-room-tv.local:8060/AVTransport",
            "http://[fe80::1234:abcd]:1400/control",
            "http://[fd12:3456:789a::1]:1400/control"
        ]
        for raw in allowed {
            let url = URL(string: raw)!
            #expect(DLNAProtocol.isAllowedControlURL(url), "Expected LAN control URL to be allowed: \(raw)")
        }

        let blocked = [
            "http://127.0.0.1:1400/control",
            "http://localhost:1400/control",
            "http://[::1]:1400/control",
            "http://169.254.169.254/latest/meta-data/",
            "https://93.184.216.34/control",
            "https://evil.example.com/control",
            "http://user:pass@192.168.1.42:1400/control",
            "file:///etc/passwd",
            "http://2130706433/control"
        ]
        for raw in blocked {
            let url = URL(string: raw)!
            #expect(!DLNAProtocol.isAllowedControlURL(url), "Expected unsafe control URL to be blocked: \(raw)")
        }
    }

    @Test("SetAVTransportURI escapes XML/DIDL-Lite injection, strips control chars, and blocks private media")
    func setAVTransportURIEscapingAndPrivacy() throws {
        let control = URL(string: "http://192.168.1.50:1400/AVTransport/control")!
        let page = URL(string: "https://example.org/watch")!

        let tricky = try MediaCandidate(
            url: URL(string: "https://cdn.example.org/movie.mp4?a=1&b=2&token=secret999")!,
            pageURL: page,
            title: "Tom & Jerry <script>alert(\"x\")</script> 'Live'\u{0000}\u{0007}"
        )
        let req = try DLNAProtocol.setAVTransportURI(controlURL: control, candidate: tricky)
        #expect(req.soapAction == "\"urn:schemas-upnp-org:service:AVTransport:1#SetAVTransportURI\"")
        #expect(!req.body.contains("<script>"))
        #expect(!req.body.contains("\u{0000}"))
        #expect(req.body.contains("a=1&amp;b=2"))
        #expect(req.body.contains("&amp;lt;script&amp;gt;"))
        #expect(!req.description.contains("secret999"))

        let privateMedia = try MediaCandidate(
            url: URL(string: "https://cdn.example.org/private.mp4")!,
            pageURL: page,
            title: "Private",
            isPrivate: true
        )
        #expect(throws: DLNAProtocolError.privateMediaDisallowed) {
            _ = try DLNAProtocol.setAVTransportURI(controlURL: control, candidate: privateMedia)
        }

        let publicControl = URL(string: "https://attacker.example.com/control")!
        #expect(throws: DLNAProtocolError.nonLocalControlURL) {
            _ = try DLNAProtocol.play(controlURL: publicControl)
        }
    }

    @Test("SOAP transport actions and GetPositionInfo / GetTransportInfo response parsing")
    func soapActionsAndResponseParsers() throws {
        let control = URL(string: "http://192.168.1.50:1400/AVTransport/control")!
        let seekReq = try DLNAProtocol.seek(controlURL: control, seconds: 3723.9)
        #expect(seekReq.body.contains("<Unit>REL_TIME</Unit><Target>01:02:03</Target>"))
        #expect(throws: DLNAProtocolError.invalidSeekPosition) {
            _ = try DLNAProtocol.seek(controlURL: control, seconds: -5)
        }

        let posXML = """
        <?xml version="1.0" encoding="utf-8"?>
        <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/">
          <s:Body>
            <u:GetPositionInfoResponse xmlns:u="urn:schemas-upnp-org:service:AVTransport:1">
              <Track>1</Track>
              <TrackDuration>01:25:30</TrackDuration>
              <TrackURI>https://cdn.example.org/clip.mp4?a=1&amp;b=2</TrackURI>
              <RelTime>00:12:45.500</RelTime>
            </u:GetPositionInfoResponse>
          </s:Body>
        </s:Envelope>
        """
        let pos = try DLNAProtocol.parseGetPositionInfoResponse(posXML)
        #expect(pos.trackDurationSeconds == 5130)
        #expect(pos.relativeTimeSeconds == 765.5)
        #expect(pos.trackURI == "https://cdn.example.org/clip.mp4?a=1&b=2")

        let transportXML = """
        <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/">
          <s:Body>
            <u:GetTransportInfoResponse xmlns:u="urn:schemas-upnp-org:service:AVTransport:1">
              <CurrentTransportState>PAUSED_PLAYBACK</CurrentTransportState>
              <CurrentTransportStatus>OK</CurrentTransportStatus>
              <CurrentSpeed>1</CurrentSpeed>
            </u:GetTransportInfoResponse>
          </s:Body>
        </s:Envelope>
        """
        let info = try DLNAProtocol.parseGetTransportInfoResponse(transportXML)
        #expect(info.state == .paused)
        #expect(info.status == "OK")
        #expect(info.speed == "1")

        // Reject DOCTYPE / XXE payloads.
        #expect(throws: DLNAProtocolError.malformedSOAPResponse) {
            _ = try DLNAProtocol.parseGetTransportInfoResponse("<!DOCTYPE foo><GetTransportInfoResponse><CurrentTransportState>PLAYING</CurrentTransportState></GetTransportInfoResponse>")
        }
    }

    // MARK: - CastDestinationRouter

    @Test("CastDestinationRouter enforces privacy isolation, DASH routing, multiview, and subtitle ranking")
    func destinationRouterScoringAndPrivacy() throws {
        let page = URL(string: "https://example.org")!
        let sub = try SubtitleTrack(
            url: URL(string: "https://cdn.example.org/en.vtt")!,
            language: "en",
            label: "English"
        )

        // 1. Private HLS source isolates cloud Google Cast & unencrypted DLNA/Roku.
        let privateHLS = try MediaCandidate(
            url: URL(string: "https://cdn.example.org/private.m3u8")!,
            pageURL: page,
            title: "Private Live",
            isPrivate: true,
            subtitles: [sub]
        )
        let privateDecision = CastDestinationRouter.route(candidate: privateHLS)
        #expect(privateDecision.recommended?.destination.kind == .openScreenTV)
        #expect(privateDecision.privacyIsolatedKinds.contains(.googleCast))
        #expect(privateDecision.privacyIsolatedKinds.contains(.dlna))
        #expect(privateDecision.privacyIsolatedKinds.contains(.roku))

        let castEntry = try #require(privateDecision.ranked.first { $0.destination.kind == .googleCast })
        #expect(!castEntry.isEligible)
        #expect(!castEntry.warnings.isEmpty)

        // 2. Public DASH source disqualifies Apple-only OpenScreen TV & AirPlay, routing to Web Receiver.
        let dashSource = try MediaCandidate(
            url: URL(string: "https://cdn.example.org/manifest.mpd")!,
            pageURL: page,
            title: "DASH Stream"
        )
        let dashDecision = CastDestinationRouter.route(candidate: dashSource)
        #expect(dashDecision.recommended?.destination.kind == .webReceiver)
        let tvEntry = try #require(dashDecision.ranked.first { $0.destination.kind == .openScreenTV })
        #expect(!tvEntry.isEligible)

        // 3. Multiview requirement narrows eligible targets to OpenScreen TV and Web Receiver.
        let publicHLS = try MediaCandidate(
            url: URL(string: "https://cdn.example.org/live.m3u8")!,
            pageURL: page,
            title: "Sports Feed"
        )
        let mvDecision = CastDestinationRouter.route(
            candidate: publicHLS,
            preferences: CastRoutingPreferences(requireMultiview: true)
        )
        let eligibleKinds = mvDecision.ranked.filter(\.isEligible).map(\.destination.kind)
        #expect(eligibleKinds == [.openScreenTV, .webReceiver])

        // 4. User preferred destination boosts eligible target to top.
        let preferredAirPlay = CastDestinationRouter.route(
            candidate: publicHLS,
            preferences: CastRoutingPreferences(preferredKind: .airPlay)
        )
        #expect(preferredAirPlay.recommended?.destination.kind == .airPlay)
    }
}
