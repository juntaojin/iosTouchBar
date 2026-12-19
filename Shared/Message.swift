import Foundation

enum ScrollPhase: UInt8 { case began, changed, ended, momentumBegan, momentumChanged, momentumEnded }
enum MouseButton: UInt8 { case left, right }
enum GesturePhase: UInt8 { case began, changed, ended, cancelled }
enum SwipeKind: UInt8 { case horizontal, vertical, pinch }
enum PadAction: UInt8 { case smartZoom, lookUp, notificationCenter }

/// 协议见 docs/PROTOCOL.md
enum Message: Equatable {
    case hello(String)
    case move(dx: Float, dy: Float)
    case button(MouseButton, down: Bool)
    case scroll(ScrollPhase, dx: Float, dy: Float)
    /// progress 为累计进度，velocity 为每秒进度；向右、向上、张开为正
    case swipe(SwipeKind, GesturePhase, progress: Float, velocity: Float)
    /// 相对上一次的缩放增量
    case zoom(GesturePhase, Float)
    /// 相对上一次的旋转角度，逆时针为正
    case rotate(GesturePhase, Float)
    case action(PadAction)
    case ping
    case ready(String)
    case pong
    case config(TrackpadConfig)

    func encoded() -> Data {
        switch self {
        case .hello(let name): return Data([0x01]) + Data(name.utf8.prefix(200))
        case .move(let dx, let dy): return Data([0x02]) + dx.bytes + dy.bytes
        case .button(let b, let down): return Data([0x03, b.rawValue, down ? 1 : 0])
        case .scroll(let p, let dx, let dy): return Data([0x04, p.rawValue]) + dx.bytes + dy.bytes
        case .ping: return Data([0x05])
        case .swipe(let k, let p, let a, let v): return Data([0x06, k.rawValue, p.rawValue]) + a.bytes + v.bytes
        case .zoom(let p, let a): return Data([0x07, p.rawValue]) + a.bytes
        case .rotate(let p, let a): return Data([0x08, p.rawValue]) + a.bytes
        case .action(let a): return Data([0x09, a.rawValue])
        case .config(let c): return Data([0x83]) + ((try? JSONEncoder().encode(c)) ?? Data())
        case .ready(let name): return Data([0x81]) + Data(name.utf8.prefix(200))
        case .pong: return Data([0x82])
        }
    }

    /// 未知或格式不对的消息返回 nil
    init?(_ data: Data) {
        let b = [UInt8](data)
        guard let type = b.first else { return nil }
        switch type {
        case 0x01: self = .hello(String(decoding: b.dropFirst(), as: UTF8.self))
        case 0x02:
            guard b.count == 9, let x = Float(b[1..<5]), let y = Float(b[5..<9]) else { return nil }
            self = .move(dx: x, dy: y)
        case 0x03:
            guard b.count == 3, let button = MouseButton(rawValue: b[1]) else { return nil }
            self = .button(button, down: b[2] != 0)
        case 0x04:
            guard b.count == 10, let p = ScrollPhase(rawValue: b[1]),
                  let x = Float(b[2..<6]), let y = Float(b[6..<10]) else { return nil }
            self = .scroll(p, dx: x, dy: y)
        case 0x05: self = .ping
        case 0x06:
            guard b.count == 11, let k = SwipeKind(rawValue: b[1]), let p = GesturePhase(rawValue: b[2]),
                  let a = Float(b[3..<7]), let v = Float(b[7..<11]) else { return nil }
            self = .swipe(k, p, progress: a, velocity: v)
        case 0x07, 0x08:
            guard b.count == 6, let p = GesturePhase(rawValue: b[1]), let a = Float(b[2..<6]) else { return nil }
            self = type == 0x07 ? .zoom(p, a) : .rotate(p, a)
        case 0x09:
            guard b.count == 2, let a = PadAction(rawValue: b[1]) else { return nil }
            self = .action(a)
        case 0x83:
            guard let c = try? JSONDecoder().decode(TrackpadConfig.self, from: data.dropFirst()) else { return nil }
            self = .config(c)
        case 0x81: self = .ready(String(decoding: b.dropFirst(), as: UTF8.self))
        case 0x82: self = .pong
        default: return nil
        }
    }
}

private extension Float {
    var bytes: Data { withUnsafeBytes(of: bitPattern.bigEndian) { Data($0) } }
    /// 拒绝 NaN、无穷和离谱的数值
    init?(_ b: ArraySlice<UInt8>) {
        let v = Float(bitPattern: b.reduce(UInt32(0)) { $0 << 8 | UInt32($1) })
        guard v.isFinite, abs(v) <= 10_000 else { return nil }
        self = v
    }
}
