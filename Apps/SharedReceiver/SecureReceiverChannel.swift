import Foundation
import Network
import Security

@MainActor
final class SecureReceiverChannel {
    let connection: NWConnection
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
    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                guard let self else { return }
                switch state {
                case .ready: self.timeout?.cancel(); self.onState?("Connected"); self.receiveHeader()
                case .failed, .cancelled: self.timeout?.cancel(); self.onState?("Disconnected — retry pairing or check the TV code")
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
    func cancel() { timeout?.cancel(); connection.cancel() }
    func send(_ packet: ReceiverPacket) {
        guard let data = try? ReceiverWire.encode(packet) else { cancel(); return }
        connection.send(content: data, completion: .contentProcessed { [weak self] error in
            if error != nil { Task { @MainActor in self?.cancel() } }
        })
    }
    private func receiveHeader() {
        connection.receive(minimumIncompleteLength: 4, maximumLength: 4) { [weak self] data, _, complete, error in
            Task { @MainActor in
                guard let self else { return }
                guard error == nil, !complete, let data, let size = ReceiverWire.length(data) else { self.cancel(); return }
                self.receiveBody(size)
            }
        }
    }
    private func receiveBody(_ size: Int) {
        connection.receive(minimumIncompleteLength: size, maximumLength: size) { [weak self] data, _, complete, error in
            Task { @MainActor in
                guard let self else { return }
                guard error == nil, !complete, let data, data.count == size,
                      let packet = try? JSONDecoder().decode(ReceiverPacket.self, from: data),
                      packet.command?.isValid != false else { self.cancel(); return }
                self.onPacket?(packet); self.receiveHeader()
            }
        }
    }
}
