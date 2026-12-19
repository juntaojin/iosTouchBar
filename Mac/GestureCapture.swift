#if DEBUG
import AppKit

/// 开发用：`--capture <输出文件> <秒数>`，只记录类型 29/30 的手势事件，用来对照合成事件的字段
enum GestureCapture {
    private static var lines: [String] = []

    static func runIfRequested() {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--capture"), args.count > i + 2, let seconds = Double(args[i + 2]) else { return }
        let callback: CGEventTapCallBack = { _, type, event, _ in
            if type.rawValue == 29 || type.rawValue == 30 { GestureCapture.record(type, event) }
            return Unmanaged.passUnretained(event)
        }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                                          eventsOfInterest: 1 << 29 | 1 << 30, callback: callback, userInfo: nil) else {
            try? "tap failed".write(toFile: args[i + 1], atomically: true, encoding: .utf8)
            exit(1)
        }
        CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
        // 先发一组合成事件，确认它们能否通过
        SystemGestures.dockSwipe(.horizontal, offset: 0, .began)
        SystemGestures.dockSwipe(.horizontal, offset: 0.1, .changed)
        SystemGestures.dockSwipe(.horizontal, offset: 0.1, .cancelled)
        CFRunLoopRunInMode(.defaultMode, seconds, false)
        try? lines.joined(separator: "\n").write(toFile: args[i + 1], atomically: true, encoding: .utf8)
        exit(0)
    }

    private static func record(_ type: CGEventType, _ e: CGEvent) {
        var parts: [String] = []
        for n in UInt32(39)..<200 where n != 58 {
            guard let f = CGEventField(rawValue: n) else { continue }
            let a = e.getIntegerValueField(f), d = e.getDoubleValueField(f)
            if a != 0 || d != 0 { parts.append(Double(a) == d ? "\(n)=\(a)" : "\(n)=\(a)|\(d)") }
        }
        let data = (e.data as Data?)?.base64EncodedString() ?? ""
        lines.append("\(type.rawValue) sub=\(e.getIntegerValueField(CGEventField(rawValue: 110)!)) \(parts.joined(separator: " ")) #\(data)")
    }
}
#endif
