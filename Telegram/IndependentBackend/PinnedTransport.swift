import Foundation
import Network
import Security

/// One authenticated JSON line per TLS connection. The private service's
/// certificate is issued for localhost even when reached through a tunnel.
final class PinnedTransport {
    private let queue = DispatchQueue(label: "chat.tls")
    private var active: [UUID: Exchange] = [:]

    func send(host: String, port: Int, pem: String, request: [String: Any],
              completion: @escaping (Bool, Any) -> Void) {
        queue.async { [self] in
            guard self.active.count < 12 else {
                completion(false, "busy")
                return
            }
            guard let endpoint = UInt16(exactly: port), endpoint > 0,
                  let number = NWEndpoint.Port(rawValue: endpoint),
                  !host.isEmpty, host.utf8.count <= 253,
                  host.range(of: #"^[A-Za-z0-9:.\-]+$"#, options: .regularExpression) != nil,
                  let certificate = Self.pinnedCertificate(pem),
                  JSONSerialization.isValidJSONObject(request),
                  var bytes = try? JSONSerialization.data(withJSONObject: request),
                  bytes.count <= 2 * 1024 * 1024 else {
                completion(false, "configuration")
                return
            }
            bytes.append(10)
            let tls = NWProtocolTLS.Options()
            let options = tls.securityProtocolOptions
            sec_protocol_options_set_min_tls_protocol_version(options, .TLSv13)
            sec_protocol_options_set_tls_server_name(options, "localhost")
            sec_protocol_options_set_verify_block(options, { _, reference, verify in
                let trust = sec_trust_copy_ref(reference).takeRetainedValue()
                verify(Self.trusted(trust, anchor: certificate))
            }, self.queue)
            let params = NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
            let socket = NWConnection(host: NWEndpoint.Host(host), port: number, using: params)
            let ticket = UUID()
            let exchange = Exchange(socket: socket) { [weak self] ok, reply in
                self?.active[ticket] = nil
                completion(ok, reply)
            }
            self.active[ticket] = exchange
            exchange.start(queue: self.queue, bytes: bytes)
        }
    }

    func cancel() {
        queue.async {
            for exchange in Array(self.active.values) {
                exchange.finish(false, "cancelled")
            }
        }
    }

    private static func pinnedCertificate(_ pem: String) -> SecCertificate? {
        let first = "-----BEGIN CERTIFICATE-----"
        let last = "-----END CERTIFICATE-----"
        let text = pem.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.utf8.count <= 16384, text.hasPrefix(first), text.hasSuffix(last) else { return nil }
        let content = text.dropFirst(first.count).dropLast(last.count)
            .filter { !$0.isWhitespace }
        guard let bytes = Data(base64Encoded: String(content)) else { return nil }
        return SecCertificateCreateWithData(nil, bytes as CFData)
    }

    private static func trusted(_ trust: SecTrust, anchor: SecCertificate) -> Bool {
        let policy = SecPolicyCreateSSL(true, "localhost" as CFString)
        guard SecTrustSetPolicies(trust, policy) == errSecSuccess,
              SecTrustSetAnchorCertificates(trust, [anchor] as CFArray) == errSecSuccess,
              SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess,
              SecTrustSetNetworkFetchAllowed(trust, false) == errSecSuccess,
              SecTrustEvaluateWithError(trust, nil),
              let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let leaf = chain.first else { return false }
        return (SecCertificateCopyData(leaf) as Data) == (SecCertificateCopyData(anchor) as Data)
    }
}

private final class Exchange {
    let socket: NWConnection
    private var completion: ((Bool, Any) -> Void)?
    private var buffer = Data()
    private var sent = false

    init(socket: NWConnection, completion: @escaping (Bool, Any) -> Void) {
        self.socket = socket
        self.completion = completion
    }

    func start(queue: DispatchQueue, bytes: Data) {
        queue.asyncAfter(deadline: .now() + 20) { [weak self] in
            self?.finish(false, "timeout")
        }
        socket.stateUpdateHandler = { [weak self] state in
            guard let self = self, self.completion != nil else { return }
            switch state {
            case .ready:
                guard !self.sent else { return }
                self.sent = true
                self.socket.send(content: bytes, completion: .contentProcessed { [weak self] error in
                    if error != nil { self?.finish(false, "send") }
                    else { self?.read() }
                })
            case .failed, .cancelled:
                self.finish(false, "connection")
            default:
                break
            }
        }
        socket.start(queue: queue)
    }

    private func read() {
        guard completion != nil else { return }
        socket.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, eof, error in
            guard let self = self, self.completion != nil else { return }
            guard error == nil, let data = data, !data.isEmpty,
                  data.count + self.buffer.count <= 7 * 1024 * 1024 else {
                self.finish(false, "response")
                return
            }
            self.buffer.append(data)
            if let end = data.firstIndex(of: 10) {
                guard end == data.index(before: data.endIndex),
                      let object = try? JSONSerialization.jsonObject(with: self.buffer) as? [String: Any] else {
                    self.finish(false, "response")
                    return
                }
                self.finish(true, object)
            } else if eof {
                self.finish(false, "response")
            } else {
                self.read()
            }
        }
    }

    func finish(_ ok: Bool, _ value: Any) {
        guard let done = completion else { return }
        completion = nil
        socket.stateUpdateHandler = nil
        socket.cancel()
        buffer.removeAll(keepingCapacity: false)
        done(ok, value)
    }
}
