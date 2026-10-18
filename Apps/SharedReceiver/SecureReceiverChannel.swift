import Foundation
import Network
import Security
import CryptoKit

@MainActor
final class SecureReceiverChannel {
    let connection: NWConnection
    private(set) var peerFingerprint: String?
    private var cancelled = false
    var onPacket: ((ReceiverPacket) -> Void)?
    var onState: ((String) -> Void)?
    private var timeout: Task<Void, Never>?
    init(connection: NWConnection) { self.connection = connection }
    static func parameters(key: Data) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let secret = key.withUnsafeBytes { DispatchData(bytes: $0) }
        let identity = Data("OpenScreen-v1".utf8).withUnsafeBytes { DispatchData(bytes: $0) }
        sec_protocol_options_add_pre_shared_key(tls.securityProtocolOptions, secret as __DispatchData, identity as __DispatchData)
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
        sec_protocol_options_append_tls_ciphersuite(tls.securityProtocolOptions, tls_ciphersuite_t(rawValue: UInt16(TLS_PSK_WITH_AES_128_GCM_SHA256))!)
        let parameters = NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
        parameters.includePeerToPeer = true
        return parameters
    }
    /// Unknown certificates establish encrypted first-use transport only. Application approval
    /// must authorize commands; a saved pin is checked before a remembered connection opens.
    static func approvalParameters(identity: DeviceIdentity, expectedPeerFingerprint: String? = nil) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_local_identity(tls.securityProtocolOptions, sec_identity_create(identity.identity)!)
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv13)
        sec_protocol_options_set_max_tls_protocol_version(tls.securityProtocolOptions, .TLSv13)
        sec_protocol_options_set_peer_authentication_required(tls.securityProtocolOptions, true)
        sec_protocol_options_set_tls_resumption_enabled(tls.securityProtocolOptions, false)
        sec_protocol_options_set_tls_tickets_enabled(tls.securityProtocolOptions, false)
        sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { @Sendable metadata, _, complete in
            guard let actual = certificateFingerprint(metadata) else { complete(false); return }
            complete(expectedPeerFingerprint == nil || expectedPeerFingerprint == actual)
        }, DispatchQueue(label: "OpenScreen.certificate-verification"))
        let parameters = NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
        parameters.includePeerToPeer = true
        return parameters
    }

    nonisolated private static func certificateFingerprint(_ metadata: sec_protocol_metadata_t) -> String? {
        var fingerprint: String?
        sec_protocol_metadata_access_peer_certificate_chain(metadata) { certificate in
            guard fingerprint == nil else { return }
            let reference = sec_certificate_copy_ref(certificate).takeRetainedValue()
            let bytes = SecCertificateCopyData(reference) as Data
            fingerprint = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        }
        return fingerprint
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                guard let self, !self.cancelled else { return }
                switch state {
                case .ready:
                    self.timeout?.cancel()
                    if let metadata = self.connection.metadata(definition: NWProtocolTLS.definition) as? NWProtocolTLS.Metadata {
                        self.peerFingerprint = Self.certificateFingerprint(metadata.securityProtocolMetadata)
                    }
                    self.onState?("Connected")
                    self.receiveHeader()
                case .waiting(let error):
                    if case .tls = error { self.cancel() }
                case .failed, .cancelled: self.timeout?.cancel(); self.onState?("Disconnected — choose the TV to reconnect")
                default: break
                }
            }
        }
        connection.start(queue: .main)
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(12))
            guard !Task.isCancelled else { return }
            self?.cancel()
        }
    }
    func cancel() {
        guard !cancelled else { return }
        cancelled = true
        timeout?.cancel()
        connection.cancel()
        onState?("Disconnected — choose the TV to reconnect")
    }
    func send(_ packet: ReceiverPacket) {
        guard !cancelled else { return }
        guard let data = try? ReceiverWire.encode(packet) else { cancel(); return }
        connection.send(content: data, completion: .contentProcessed { [weak self] error in
            if error != nil { Task { @MainActor in self?.cancel() } }
        })
    }
    private func receiveHeader() {
        connection.receive(minimumIncompleteLength: 4, maximumLength: 4) { [weak self] data, _, complete, error in
            Task { @MainActor in
                guard let self, !self.cancelled else { return }
                guard error == nil, !complete, let data, let size = ReceiverWire.length(data) else { self.cancel(); return }
                self.receiveBody(size)
            }
        }
    }
    private func receiveBody(_ size: Int) {
        connection.receive(minimumIncompleteLength: size, maximumLength: size) { [weak self] data, _, complete, error in
            Task { @MainActor in
                guard let self, !self.cancelled else { return }
                guard error == nil, !complete, let data, data.count == size,
                      let packet = try? JSONDecoder().decode(ReceiverPacket.self, from: data),
                      packet.command?.isValid != false else { self.cancel(); return }
                self.onPacket?(packet); self.receiveHeader()
            }
        }
    }
}
