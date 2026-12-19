import CryptoKit
import Network
import XCTest

private final class MemoryStore: CodeStore {
    var codes: [String: String] = [:]
    func code(for c: String) -> String? { codes[c] }
    func save(_ code: String?, for c: String) { codes[c] = code }
}

final class NetworkTests: XCTestCase {
    private var server: PadServer!
    private var client: PadClient!
    private let store = MemoryStore()

    private func wait(_ what: String, _ condition: @escaping () -> Bool) {
        let ok = expectation(for: NSPredicate { _, _ in condition() }, evaluatedWith: nil)
        ok.expectationDescription = what
        wait(for: [ok], timeout: 10)
    }

    override func setUp() {
        server = PadServer(name: "测试电脑", salt: .random(16), code: "ABCD2345")
        server.start()
        wait("监听") { self.server.port != nil && self.server.port != 0 }
        client = PadClient(phoneName: "测试手机", store: store)
        client.connect(to: .hostPort(host: "127.0.0.1", port: server.port!))
        wait("要求配对码") { self.client.state == .needsCode(wrong: false) }
    }

    override func tearDown() { client.disconnect(); server.stop() }

    func testPairingAndMessages() {
        var got: [Message] = [], dropped = false
        server.onMessage = { got.append($0) }
        server.onDisconnect = { dropped = true }

        client.submit(code: "WRNG2345")
        wait("拒绝错误配对码") { self.client.state == .needsCode(wrong: true) }
        XCTAssertTrue(store.codes.isEmpty)

        client.submit(code: "abcd 2345")
        wait("已连接") { self.client.state == .connected("测试电脑") }
        XCTAssertEqual(server.status, .connected("测试手机"))
        XCTAssertEqual(Array(store.codes.values), ["ABCD2345"])

        var configs: [TrackpadConfig] = []
        client.onConfig = { configs.append($0) }
        var changed = TrackpadConfig(); changed.threeFingerDrag = true; changed.pinch = [5]
        server.config = changed
        wait("同步设置") { configs.last == changed }

        let sent: [Message] = [.move(dx: 1.5, dy: -2), .button(.left, down: true), .scroll(.changed, dx: 0, dy: 9),
                               .swipe(.vertical, .ended, progress: 0.5, velocity: 3), .zoom(.changed, 0.1),
                               .rotate(.began, 0), .action(.lookUp)]
        sent.forEach(client.send)
        wait("收到消息") { got == sent }

        client.suspend()
        wait("电脑端感知断开") { dropped && self.server.status == .waiting }
        client.resume()
        wait("免输码重连") { self.client.state == .connected("测试电脑") }

        server.setCode("ZZZZ9999")
        wait("换码后需重新配对") { self.client.state == .needsCode(wrong: true) }
    }

    func testMessageRejectsGarbage() {
        XCTAssertNil(Message(Data()))
        XCTAssertNil(Message(Data([0x02, 1])))
        XCTAssertNil(Message(Message.move(dx: .nan, dy: 0).encoded()))
        XCTAssertNil(Message(Data([0x7F, 1, 2])))
    }

    func testCipherRejectsReplay() throws {
        let key = SymmetricKey(size: .bits256)
        var a = FrameCipher(master: key, serverNonce: Data(count: 16), clientNonce: Data(count: 16), info: "c2s")
        var b = a
        let frame = try a.seal(Data([5]))
        XCTAssertEqual(try b.open(frame), Data([5]))
        XCTAssertThrowsError(try b.open(frame))
    }
}
