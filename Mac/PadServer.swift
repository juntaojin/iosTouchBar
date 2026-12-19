import CryptoKit
import Foundation
import Network

/// 监听手机连接，完成配对校验后把消息交给 onMessage。只在主队列使用。
final class PadServer {
    enum Status: Equatable { case starting, waiting, connected(String), failed(String) }

    private(set) var status = Status.starting { didSet { if status != oldValue { onStatus(status) } } }
    var onStatus: (Status) -> Void = { _ in }
    var onMessage: (Message) -> Void = { _ in }
    /// 触控板设置，变化时自动发给手机
    var config = TrackpadConfig() {
        didSet {
            guard config != oldValue else { return }
            for s in sessions.values where s.authenticated { reply(.config(config), s) }
        }
    }
    /// 已配对的手机断开（或被替换）
    var onDisconnect: () -> Void = {}

    private final class Session {
        let link: FramedConnection
        let nonce = Data.random(16)
        var incoming: FrameCipher?
        var outgoing: FrameCipher?
        var authenticated = false
        var lastSeen = Date()
        init(_ link: FramedConnection) { self.link = link }
    }

    private let name: String
    private let salt: Data
    private var master: SymmetricKey
    private var listener: NWListener?
    private var sessions: [ObjectIdentifier: Session] = [:]
    private var timer: Timer?

    init(name: String, salt: Data, code: String) {
        self.name = name
        self.salt = salt
        master = PairingCode.masterKey(code: code, salt: salt)
    }

    var port: NWEndpoint.Port? { listener?.port }

    func start() {
        do {
            let l = try NWListener(using: FramedConnection.parameters)
            l.service = NWListener.Service(name: name, type: padServiceType)
            l.newConnectionHandler = { [weak self] in self?.accept($0) }
            l.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready: if self.status == .starting { self.status = .waiting }
                case .waiting(let e): self.status = .failed(e.localizedDescription)
                case .failed(let e):
                    self.status = .failed(e.localizedDescription)
                    self.listener = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                        self?.status = .starting
                        self?.start()
                    }
                default: break
                }
            }
            listener = l
            l.start(queue: .main)
        } catch {
            status = .failed(error.localizedDescription)
        }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.dropStale() }
    }

    func stop() {
        timer?.invalidate()
        listener?.cancel()
        sessions.values.forEach { $0.link.close() }
    }

    /// 更换配对码，并踢掉现有连接
    func setCode(_ code: String) {
        master = PairingCode.masterKey(code: code, salt: salt)
        sessions.values.forEach { $0.link.close() }
    }

    private func dropStale() {
        for s in sessions.values where Date().timeIntervalSince(s.lastSeen) > 6 { s.link.close() }
    }

    private func accept(_ connection: NWConnection) {
        guard sessions.count < 8 else { connection.cancel(); return }
        let link = FramedConnection(connection)
        let session = Session(link)
        let id = ObjectIdentifier(link)
        sessions[id] = session
        link.onReady = { [weak self, weak session] in
            guard let self, let session else { return }
            session.link.send(Handshake.serverHello(salt: self.salt, nonce: session.nonce))
        }
        link.onFrame = { [weak self, weak session] in
            guard let self, let session else { return }
            self.handle($0, session)
        }
        link.onClose = { [weak self] in
            guard let self, let s = self.sessions.removeValue(forKey: id), s.authenticated else { return }
            self.onDisconnect()
            if !self.sessions.values.contains(where: \.authenticated) { self.status = .waiting }
        }
        link.start()
    }

    private func handle(_ frame: Data, _ s: Session) {
        guard s.incoming != nil else {
            guard let nonce = Handshake.parse(frame, bodyLength: 16) else { s.link.close(); return }
            s.incoming = FrameCipher(master: master, serverNonce: s.nonce, clientNonce: nonce, info: "c2s")
            s.outgoing = FrameCipher(master: master, serverNonce: s.nonce, clientNonce: nonce, info: "s2c")
            return
        }
        guard let plain = try? s.incoming!.open(frame) else {
            if s.authenticated { s.link.close() } else { s.link.send(Handshake.rejected, thenClose: true) }
            return
        }
        // 只有通过校验的数据才算活动，未配对的连接会超时
        s.lastSeen = Date()
        guard let message = Message(plain) else { return }
        if !s.authenticated {
            guard case .hello(let phone) = message else { s.link.close(); return }
            // 同一时间只允许一台手机控制
            for other in sessions.values where other !== s && other.authenticated { other.link.close() }
            s.authenticated = true
            reply(.ready(name), s)
            reply(.config(config), s)
            status = .connected(phone)
            return
        }
        switch message {
        case .ping: reply(.pong, s)
        case .move, .button, .scroll, .swipe, .zoom, .rotate, .action: onMessage(message)
        default: break
        }
    }

    private func reply(_ m: Message, _ s: Session) {
        if let data = try? s.outgoing?.seal(m.encoded()) { s.link.send(data) }
    }
}
