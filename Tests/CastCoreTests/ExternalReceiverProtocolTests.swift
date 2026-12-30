import Foundation
import Testing
@testable import CastCore

@Suite("ExternalReceiverDiscovery, RokuECPProtocol, and SamsungTizenProtocol")
struct ExternalReceiverProtocolTests {

    // MARK: - SSDP & DIAL Discovery

    @Test("SSDP M-SEARCH request builder supports all search targets and validates MX bounds")
    func ssdpMSearchBuilder() throws {
        let rokuRequest = try ExternalReceiverDiscovery.buildMSearchRequest(target: .rokuECP, mxSeconds: 3)
        #expect(rokuRequest.contains("M-SEARCH * HTTP/1.1\r\n"))
        #expect(rokuRequest.contains("HOST: 239.255.255.250:1900\r\n"))
        #expect(rokuRequest.contains("MAN: \"ssdp:discover\"\r\n"))
        #expect(rokuRequest.contains("MX: 3\r\n"))
        #expect(rokuRequest.contains("ST: roku:ecp\r\n"))
        #expect(rokuRequest.hasSuffix("\r\n\r\n"))

        #expect(throws: ExternalReceiverDiscoveryError.invalidMX) {
            _ = try ExternalReceiverDiscovery.buildMSearchRequest(target: .all, mxSeconds: 0)
        }
        #expect(throws: ExternalReceiverDiscoveryError.invalidMX) {
            _ = try ExternalReceiverDiscovery.buildMSearchRequest(target: .all, mxSeconds: 6)
        }
    }

    @Test("SSDP response parser extracts Roku/DIAL headers and builds privacy-redacted device records")
    func ssdpResponseParsingAndDIAL() throws {
        let raw = [
            "HTTP/1.1 200 OK",
            "CACHE-CONTROL: max-age=3600",
            "ST: roku:ecp",
            "USN: uuid:roku:ecp:YR0011223344",
            "LOCATION: http://192.168.1.42:8060/",
            "SERVER: Roku/13.0.0 UPnP/1.0 Roku/13.0.0",
            "Application-URL: http://192.168.1.42:8060/dial/apps/",
            "",
            ""
        ].joined(separator: "\r\n")

        let response = try ExternalReceiverDiscovery.parseSSDPResponse(raw)
        #expect(response.location.absoluteString == "http://192.168.1.42:8060/")
        #expect(response.searchTarget == "roku:ecp")
        #expect(response.uniqueServiceName == "uuid:roku:ecp:YR0011223344")
        #expect(response.cacheControlMaxAge == 3600)
        #expect(response.applicationURL?.absoluteString == "http://192.168.1.42:8060/dial/apps/")
        #expect(ExternalReceiverDiscovery.inferFamily(from: response) == .rokuECP)

        let device = ExternalReceiverDiscovery.makeDevice(from: response, friendlyName: "Living Room Roku")
        #expect(device?.family == .rokuECP)
        #expect(device?.host == "192.168.1.42")
        #expect(device?.port == 8060)
        #expect(device?.friendlyName == "Living Room Roku")
    }

    @Test("Local-network host validator allows RFC 1918, IPv4 link-local, IPv6 link-local & ULA and blocks SSRF targets")
    func localNetworkSSRFGuard() throws {
        // Allowed local targets
        #expect(ExternalReceiverDiscovery.isLocalNetworkHost("10.0.0.5"))
        #expect(ExternalReceiverDiscovery.isLocalNetworkHost("172.16.4.20"))
        #expect(ExternalReceiverDiscovery.isLocalNetworkHost("192.168.50.10"))
        #expect(ExternalReceiverDiscovery.isLocalNetworkHost("169.254.12.34"))
        #expect(ExternalReceiverDiscovery.isLocalNetworkHost("fe80::1"))
        #expect(ExternalReceiverDiscovery.isLocalNetworkHost("[fe80::1%en0]"))
        #expect(ExternalReceiverDiscovery.isLocalNetworkHost("fd12:3456:789a::1"))

        // Rejected external, loopback, metadata, DNS, and malformed targets
        #expect(!ExternalReceiverDiscovery.isLocalNetworkHost("8.8.8.8"))
        #expect(!ExternalReceiverDiscovery.isLocalNetworkHost("127.0.0.1"))
        #expect(!ExternalReceiverDiscovery.isLocalNetworkHost("::1"))
        #expect(!ExternalReceiverDiscovery.isLocalNetworkHost("0.0.0.0"))
        #expect(!ExternalReceiverDiscovery.isLocalNetworkHost("169.254.169.254"))
        #expect(!ExternalReceiverDiscovery.isLocalNetworkHost("169.254.170.2"))
        #expect(!ExternalReceiverDiscovery.isLocalNetworkHost("localhost"))
        #expect(!ExternalReceiverDiscovery.isLocalNetworkHost("evil.example.com"))
        #expect(!ExternalReceiverDiscovery.isLocalNetworkHost("::ffff:127.0.0.1"))
        #expect(!ExternalReceiverDiscovery.isLocalNetworkHost("::ffff:8.8.8.8"))

        // Reject external LOCATION and embedded credentials in SSDP response
        let externalSSDP = "HTTP/1.1 200 OK\r\nLOCATION: http://8.8.8.8:8060/\r\nST: roku:ecp\r\n\r\n"
        #expect(throws: ExternalReceiverDiscoveryError.unsafeLocationURL) {
            _ = try ExternalReceiverDiscovery.parseSSDPResponse(externalSSDP)
        }

        let credentialedSSDP = "HTTP/1.1 200 OK\r\nLOCATION: http://admin:pass@192.168.1.42:8060/\r\nST: roku:ecp\r\n\r\n"
        #expect(throws: ExternalReceiverDiscoveryError.unsafeLocationURL) {
            _ = try ExternalReceiverDiscovery.parseSSDPResponse(credentialedSSDP)
        }

        let externalDialSSDP = [
            "HTTP/1.1 200 OK",
            "LOCATION: http://192.168.1.42:8060/",
            "ST: urn:dial-multiscreen-org:service:dial:1",
            "Application-URL: https://attacker.example.com/apps/",
            "",
            ""
        ].joined(separator: "\r\n")
        #expect(throws: ExternalReceiverDiscoveryError.unsafeApplicationURL) {
            _ = try ExternalReceiverDiscovery.parseSSDPResponse(externalDialSSDP)
        }
    }

    // MARK: - Roku ECP Protocol

    @Test("Roku device-info XML parser extracts fields, redacts serial numbers, and rejects XXE/DOCTYPE")
    func rokuDeviceInfoXMLParsingAndXXEGuard() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <device-info>
            <udn>29580010-1234-5678-9abc-def012345678</udn>
            <serial-number>YH00SECRET999</serial-number>
            <friendly-device-name>Roku Ultra &amp; Soundbar</friendly-device-name>
            <user-device-name>Living Room Roku</user-device-name>
            <default-device-name>Roku Ultra</default-device-name>
            <model-name>Roku Ultra</model-name>
            <model-number>4802X</model-number>
            <software-version>13.1.4</software-version>
            <power-mode>PowerOn</power-mode>
            <supports-find-remote>true</supports-find-remote>
        </device-info>
        """

        let info = try RokuECPProtocol.parseDeviceInfo(xml: xml)
        #expect(info.udn == "29580010-1234-5678-9abc-def012345678")
        #expect(info.displayName == "Living Room Roku")
        #expect(info.friendlyDeviceName == "Roku Ultra & Soundbar")
        #expect(info.modelNumber == "4802X")
        #expect(info.softwareVersion == "13.1.4")
        #expect(info.powerMode == "PowerOn")
        #expect(info.supportsFindRemote)
        #expect(!info.description.contains("YH00SECRET999"))
        #expect(info.description.contains("<redacted>"))

        // Reject XXE / DOCTYPE payloads
        let xxe = """
        <?xml version="1.0"?>
        <!DOCTYPE device-info [<!ENTITY xxe SYSTEM "file:///etc/passwd">]>
        <device-info><udn>&xxe;</udn></device-info>
        """
        #expect(throws: RokuECPError.xxeOrDoctypeRejected) {
            _ = try RokuECPProtocol.parseDeviceInfo(xml: xxe)
        }
    }

    @Test("Roku ECP builds PlayOnRoku launch URLs, blocks private media, validates channel IDs, and builds keypress URLs")
    func rokuLaunchPlayOnRokuAndKeypress() throws {
        let baseURL = URL(string: "http://192.168.1.42:8060")!
        let subtitle = try SubtitleTrack(
            url: URL(string: "https://cdn.example.com/captions.srt")!,
            language: "en",
            label: "English"
        )
        let publicMedia = try MediaCandidate(
            url: URL(string: "https://cdn.example.com/live/master.m3u8")!,
            pageURL: URL(string: "https://watch.example.com/live")!,
            title: "Sports Live",
            kind: .hls,
            isPrivate: false,
            subtitles: [subtitle]
        )
        let privateMedia = try MediaCandidate(
            url: URL(string: "https://cdn.example.com/private.mp4")!,
            pageURL: URL(string: "https://watch.example.com/private")!,
            title: "Private Clip",
            kind: .progressive,
            isPrivate: true
        )

        let playURL = try RokuECPProtocol.playOnRokuURL(baseURL: baseURL, candidate: publicMedia, subtitle: subtitle)
        let comps = try #require(URLComponents(url: playURL, resolvingAgainstBaseURL: false))
        #expect(comps.path == "/launch/15985")
        let queryMap = Dictionary(uniqueKeysWithValues: (comps.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        #expect(queryMap["t"] == "v")
        #expect(queryMap["u"] == "https://cdn.example.com/live/master.m3u8")
        #expect(queryMap["videoName"] == "Sports Live")
        #expect(queryMap["videoFormat"] == "hls")
        #expect(queryMap["srt"] == "https://cdn.example.com/captions.srt")

        // Private media must never be exported over unauthenticated LAN ECP.
        #expect(throws: RokuECPError.privateMediaBlocked) {
            _ = try RokuECPProtocol.playOnRokuURL(baseURL: baseURL, candidate: privateMedia)
        }

        // Channel ID path traversal rejected.
        #expect(throws: RokuECPError.invalidChannelID) {
            _ = try RokuECPProtocol.launchURL(baseURL: baseURL, channelID: "../query")
        }

        // Keypress paths
        for key in RokuKeypress.allCases {
            let keyURL = try RokuECPProtocol.keypressURL(baseURL: baseURL, key: key)
            #expect(keyURL.path == "/keypress/\(key.rawValue)")
        }
    }

    // MARK: - Samsung Tizen Protocol

    @Test("Samsung Tizen REST descriptor parser handles string booleans and redacts Wi-Fi MAC")
    func samsungDescriptorParsingAndRedaction() throws {
        let json = """
        {
          "id": "uuid:samsung-tv-001",
          "name": "Living Room Frame",
          "device": {
            "modelName": "QN65LS03D",
            "OS": "Tizen",
            "FirmwareVersion": "1602.1",
            "networkType": "wireless",
            "TokenAuthSupport": "true",
            "PowerState": "on",
            "wifiMac": "AA:BB:CC:DD:EE:FF"
          }
        }
        """

        let descriptor = try SamsungTizenProtocol.parseDeviceDescriptor(Data(json.utf8))
        #expect(descriptor.id == "uuid:samsung-tv-001")
        #expect(descriptor.name == "Living Room Frame")
        #expect(descriptor.modelName == "QN65LS03D")
        #expect(descriptor.os == "Tizen")
        #expect(descriptor.tokenAuthSupport)
        #expect(descriptor.powerState == "on")
        #expect(!descriptor.description.contains("AA:BB:CC:DD:EE:FF"))
        #expect(descriptor.description.contains("<redacted>"))

        let restURL = try SamsungTizenProtocol.deviceDescriptorURL(host: "192.168.1.90")
        #expect(restURL.absoluteString == "http://192.168.1.90:8001/api/v2/")

        #expect(throws: SamsungTizenError.unsafeDeviceHost) {
            _ = try SamsungTizenProtocol.deviceDescriptorURL(host: "127.0.0.1")
        }
    }

    @Test("Samsung WebSocket pairing defaults to wss:8002, redacts pairing tokens, and enforces TLS & privacy on media launch")
    func samsungWebSocketPairingAndMediaLaunch() throws {
        let token = SamsungPairingToken(
            tvID: "uuid:samsung-tv-001",
            token: "super-secret-tizen-token-9876",
            issuedAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
        #expect(!token.description.contains("super-secret-tizen-token-9876"))
        #expect(!token.debugDescription.contains("super-secret-tizen-token-9876"))
        #expect(token.description.contains("<redacted>"))

        let expectedBase64 = Data("OpenScreen".utf8).base64EncodedString()
        let wssURL = try SamsungTizenProtocol.remoteWebSocketURL(
            host: "192.168.1.90",
            appName: "OpenScreen",
            token: token
        )
        #expect(wssURL.scheme == "wss")
        #expect(wssURL.port == 8002)
        let comps = try #require(URLComponents(url: wssURL, resolvingAgainstBaseURL: false))
        let queryMap = Dictionary(uniqueKeysWithValues: (comps.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        #expect(queryMap["name"] == expectedBase64)
        #expect(queryMap["token"] == "super-secret-tizen-token-9876")

        // Legacy ws:// port 8001 only available via explicit opt-in.
        let legacyURL = try SamsungTizenProtocol.remoteWebSocketURL(
            host: "192.168.1.90",
            appName: "OpenScreen",
            security: .legacyInsecureOptIn
        )
        #expect(legacyURL.scheme == "ws")
        #expect(legacyURL.port == 8001)

        // Connect envelope
        let connectData = try SamsungTizenProtocol.buildConnectEnvelope(appName: "OpenScreen", token: token)
        let connectJSON = try #require(String(data: connectData, encoding: .utf8))
        #expect(connectJSON.contains("\"method\":\"ms.channel.connect\""))
        #expect(connectJSON.contains("\"name\":\"\(expectedBase64)\""))

        // Media launch enforces TLS and rejects private media.
        let publicMedia = try MediaCandidate(
            url: URL(string: "https://cdn.example.com/movie.m3u8")!,
            pageURL: URL(string: "https://watch.example.com/movie")!,
            title: "Evening Movie",
            kind: .hls,
            isPrivate: false
        )
        let privateMedia = try MediaCandidate(
            url: URL(string: "https://cdn.example.com/secret.mp4")!,
            pageURL: URL(string: "https://watch.example.com/secret")!,
            title: "Private Clip",
            kind: .progressive,
            isPrivate: true
        )

        let emitData = try SamsungTizenProtocol.buildMediaLaunchPayload(candidate: publicMedia, security: .tls)
        let emitJSON = try #require(String(data: emitData, encoding: .utf8))
        #expect(emitJSON.contains("\"method\":\"ms.channel.emit\""))
        #expect(emitJSON.contains("\"mimeType\":\"application\\/vnd.apple.mpegurl\"") || emitJSON.contains("\"mimeType\":\"application/vnd.apple.mpegurl\""))
        #expect(emitJSON.contains("\"title\":\"Evening Movie\""))

        #expect(throws: SamsungTizenError.insecureTransportNotAllowed) {
            _ = try SamsungTizenProtocol.buildMediaLaunchPayload(
                candidate: publicMedia,
                security: .legacyInsecureOptIn
            )
        }
        #expect(throws: SamsungTizenError.privateMediaBlocked) {
            _ = try SamsungTizenProtocol.buildMediaLaunchPayload(candidate: privateMedia, security: .tls)
        }
    }
}
