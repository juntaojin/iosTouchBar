import Foundation
import Network

let padServiceType = "_iostouchpad._tcp"

/// 带长度前缀的 TCP 连接。所有回调都在主队列。
final class FramedConnection {
    private let connection: NWConnection
    private var closed = false
    var onReady: (() -> Void)?
    var onFrame: ((Data) -> Void)?
    var onClose: (() -> Void)?

    static var parameters: NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = 5
        let p = NWParameters(tls: nil, tcp: tcp)
        p.serviceClass = .responsiveData
        return p
    }

    init(_ connection: NWConnection) { self.connection = connection }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready: self?.onReady?(); self?.readFrame()
            case .failed, .cancelled: self?.close()
            default: break
            }
        }
        connection.start(queue: .main)
    }

    func send(_ payload: Data, thenClose: Bool = false) {
        guard !closed else { return }
        let n = UInt16(payload.count)
        connection.send(content: Data([UInt8(n >> 8), UInt8(n & 0xFF)]) + payload,
                        completion: .contentProcessed { [weak self] error in
            if thenClose || error != nil { self?.close() }
        })
    }

    /// 幂等；onClose 只触发一次
    func close() {
        guard !closed else { return }
        closed = true
        connection.cancel()
        let callback = onClose
        onReady = nil; onFrame = nil; onClose = nil
        callback?()
    }

    private func readFrame() {
        read(2) { [weak self] head in
            let n = Int(head[0]) << 8 | Int(head[1])
            guard (1...1024).contains(n) else { self?.close(); return }
            self?.read(n) { body in
                self?.onFrame?(body)
                self?.readFrame()
            }
        }
    }

    private func read(_ n: Int, _ done: @escaping (Data) -> Void) {
        guard !closed else { return }
        connection.receive(minimumIncompleteLength: n, maximumLength: n) { [weak self] data, _, _, _ in
            guard let self, !self.closed else { return }
            guard let data, data.count == n else { self.close(); return }
            done(Data(data))
        }
    }
}
