import CryptoKit
import Foundation
import Network

protocol CodeStore {
    func code(for computer: String) -> String?
    func save(_ code: String?, for computer: String)
}

/// 连接一台电脑并完成配对。只在主队列使用。
final class PadClient {
    enum State: Equatable {
        case idle
        case connecting
        /// 需要输入配对码；wrong 表示刚才的码不对
        case needsCode(wrong: Bool)
        case connected(String)
        case reconnecting
    }

    private(set) var state = State.idle { didSet { if state != oldValue { onState(state) } } }
    var onState: (State) -> Void = { _ in }

    var onConfig: (TrackpadConfig) -> Void = { _ in }

    private let phoneName: String
    private let store: CodeStore
    private var endpoint: NWEndpoint?
    private var link: FramedConnection?
    private var incoming: FrameCipher?
    private var outgoing: FrameCipher?
    private var typedCode: String?
    private var computer: String?
    private var lastSeen = Date()
    private var timer: Timer?
    private var retry: DispatchWorkItem?
    private var keyCache: (id: String, key: SymmetricKey)?

    init(phoneName: String, store: CodeStore) {
        self.phoneName = phoneName
        self.store = store
    }

    func connect(to endpoint: NWEndpoint) {
        disconnect()
        self.endpoint = endpoint
        state = .connecting
        open()
    }

    func submit(code: String) {
        typedCode = PairingCode.normalize(code)
        state = .connecting
        open()
    }

    func disconnect() {
        dropLink()
        endpoint = nil
        typedCode = nil
        state = .idle
    }

    /// 进入后台：断开但记住电脑
    func suspend() {
        guard endpoint != nil else { return }
        dropLink()
        if case .needsCode = state { return }
        state = .reconnecting
    }

    func resume() {
        if state == .reconnecting { open() }
    }

    func send(_ m: Message) {
        guard case .connected = state else { return }
        transmit(m)
    }

    private func transmit(_ m: Message) {
        if let data = try? outgoing?.seal(m.encoded()) { link?.send(data) }
    }

    private func dropLink() {
        retry?.cancel()
        timer?.invalidate()
        link?.onClose = nil
        link?.close()
        link = nil
        incoming = nil
        outgoing = nil
    }

    private func open() {
        guard let endpoint else { return }
        dropLink()
        let l = FramedConnection(NWConnection(to: endpoint, using: FramedConnection.parameters))
        l.onFrame = { [weak self] in self?.handle($0) }
        l.onClose = { [weak self] in self?.lost() }
        link = l
        lastSeen = Date()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            guard let self else { return }
            if Date().timeIntervalSince(self.lastSeen) > 6 { self.link?.close(); return }
            if case .connected = self.state { self.transmit(.ping) }
        }
        l.start()
    }

    private func lost() {
        dropLink()
        if case .connected = state { state = .reconnecting }
        let work = DispatchWorkItem { [weak self] in self?.open() }
        retry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }

    private func askForCode(wrong: Bool) {
        dropLink()
        typedCode = nil
        state = .needsCode(wrong: wrong)
    }

    private func handle(_ frame: Data) {
        lastSeen = Date()
        guard incoming != nil else { return begin(frame) }
        guard let plain = try? incoming!.open(frame) else {
            let pairing: Bool = { if case .connected = state { return false } else { return true } }()
            if pairing && frame == Handshake.rejected {
                if typedCode == nil, let computer { store.save(nil, for: computer) }
                askForCode(wrong: true)
            } else {
                link?.close()
            }
            return
        }
        switch Message(plain) {
        case .config(let c): onConfig(c)
        case .ready(let name):
            if let typedCode, let computer { store.save(typedCode, for: computer) }
            typedCode = nil
            state = .connected(name)
        default: break
        }
    }

    private func begin(_ frame: Data) {
        guard let body = Handshake.parse(frame, bodyLength: 32) else { link?.close(); return }
        let salt = body.prefix(16), serverNonce = body.suffix(16)
        let id = salt.map { String(format: "%02x", $0) }.joined()
        computer = id
        guard let code = typedCode ?? store.code(for: id) else { askForCode(wrong: false); return }
        let cacheID = id + code
        if keyCache?.id != cacheID { keyCache = (cacheID, PairingCode.masterKey(code: code, salt: Data(salt))) }
        let master = keyCache!.key
        let nonce = Data.random(16)
        incoming = FrameCipher(master: master, serverNonce: Data(serverNonce), clientNonce: nonce, info: "s2c")
        outgoing = FrameCipher(master: master, serverNonce: Data(serverNonce), clientNonce: nonce, info: "c2s")
        link?.send(Handshake.clientHello(nonce: nonce))
        transmit(.hello(phoneName))
    }
}
