#if DEBUG
import AppKit

/// 开发用：`open -n TouchPadReceiver.app --args --selftest <输出文件> h+ v+ v- …`
/// 逐个触发系统手势（h 横向、v 纵向、p 捏合、n 通知中心），按时间轴记录桌面与窗口的变化
enum SelfTest {
    static func runIfRequested() {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--selftest"), args.count > i + 1 else { return }
        typealias Conn = @convention(c) () -> Int32
        typealias Space = @convention(c) (Int32) -> UInt64
        let h = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
        let conn = unsafeBitCast(dlsym(h, "CGSMainConnectionID"), to: Conn.self)()
        let active = unsafeBitCast(dlsym(h, "CGSGetActiveSpace"), to: Space.self)
        var log = "trusted \(AXIsProcessTrusted())\n", last = ""
        let t0 = ProcessInfo.processInfo.systemUptime
        func sample(_ tag: String) {
            let w = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
            var n: [String: Int] = [:]
            for x in w {
                let o = x["kCGWindowOwnerName"] as? String ?? "?"
                if ["Dock", "程序坞", "WindowManager", "通知中心"].contains(o) { n["\(o)/\(x["kCGWindowLayer"] ?? 0)", default: 0] += 1 }
            }
            let s = "space=\(active(conn)) windows=\(w.count) " + n.sorted { $0.key < $1.key }.map { "\($0.key)x\($0.value)" }.joined(separator: " ")
            guard s != last else { return }
            last = s
            let idle = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: CGEventType(rawValue: ~0)!)
            log += String(format: "  %.2f %@ idle=%.1f ", ProcessInfo.processInfo.systemUptime - t0, tag, idle) + s + "\n"
        }
        sample("start")
        for g in args[(i + 2)...] {
            log += String(format: "%.2f > %@\n", ProcessInfo.processInfo.systemUptime - t0, g)
            let sign = g.contains("-") ? -1.0 : 1.0
            if g.hasPrefix("n") {
                log += "  press \(SystemGestures.toggleNotificationCenter())\n"
            } else if g == "esc" {
                for down in [true, false] { CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: down)?.post(tap: .cghidEventTap) }
            } else {
                let axis: SystemGestures.DockAxis = g.hasPrefix("h") ? .horizontal : g.hasPrefix("v") ? .vertical : .pinch
                // 后缀 z：开始事件的进度为 0
                SystemGestures.dockSwipe(axis, offset: g.hasSuffix("z") ? 0 : sign * 0.01, .began)
                // 形如 v+0.3 可指定总进度，默认 0.8
                let total = Double(g.filter { "0123456789.".contains($0) }) ?? 0.8
                for k in 1...20 {
                    usleep(12_000)
                    SystemGestures.dockSwipe(axis, offset: sign * Double(k) * total / 20, .changed)
                    if k % 5 == 0 { sample("move") }
                }
                SystemGestures.dockSwipe(axis, offset: sign * total, velocity: sign * total / 0.25, .ended)
            }
            for _ in 0..<25 { usleep(100_000); sample("after") }
        }
        try? log.write(toFile: args[i + 1], atomically: true, encoding: .utf8)
        exit(0)
    }
}
#endif
