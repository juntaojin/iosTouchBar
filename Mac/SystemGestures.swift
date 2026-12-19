import AppKit
import ApplicationServices

/// 合成 macOS 的触控板手势事件。
/// 字段编号没有公开文档（来自社区逆向），系统大版本更新后需用 --selftest 重新验证。
enum SystemGestures {
    enum Phase: Int64 { case began = 1, changed = 2, ended = 4, cancelled = 8 }
    enum DockAxis: Int64 { case horizontal = 1, vertical = 2, pinch = 3 }

    private static func field(_ n: UInt32) -> CGEventField { CGEventField(rawValue: n)! }

    static func gestureEvent(subtype: Int64, phase: Phase?) -> CGEvent? {
        guard let e = CGEvent(source: nil) else { return nil }
        e.setIntegerValueField(field(55), value: 29)
        e.setIntegerValueField(field(110), value: subtype)
        if let phase { e.setIntegerValueField(field(132), value: phase.rawValue) }
        return e
    }

    static func magnifyEvent(_ amount: Double, _ phase: Phase) -> CGEvent? {
        let e = gestureEvent(subtype: 8, phase: phase)
        e?.setDoubleValueField(field(113), value: amount)
        return e
    }

    static func rotateEvent(degrees: Double, _ phase: Phase) -> CGEvent? {
        let e = gestureEvent(subtype: 5, phase: phase)
        e?.setDoubleValueField(field(114), value: degrees)
        return e
    }

    static func smartMagnifyEvent() -> CGEvent? { gestureEvent(subtype: 22, phase: nil) }

    /// 生成一个程序坞手势事件（切换桌面、调度中心、应用程序窗口、启动台、显示桌面）。
    /// offset 是累计进度，1 约等于一整屏；手指向右、向上为正；捏合为负、张开为正。velocity 单位是进度/秒，只在结束时使用。
    ///
    /// macOS 27 的程序坞读取事件里嵌入的 HID 数据（序列化字段 109），只填 CGEvent 字段不起作用，
    /// 所以先填字段、序列化、插入 HID 数据，再还原成事件。
    static func dockSwipeEvent(_ axis: DockAxis, offset: Double, velocity: Double = 0, _ phase: Phase,
                               natural: Bool = true) -> CGEvent? {
        guard let e = CGEvent(source: nil) else { return nil }
        let ended = phase == .ended || phase == .cancelled
        // 自然滚动时 CGEvent 字段与 HID 数据符号相反
        let sign = natural ? -1.0 : 1.0
        let asFloat = { (v: Int64) in Double(Float(bitPattern: UInt32(v))) }
        let integers: [(UInt32, Int64)] = [
            (45, 1), (55, 30), (110, 23), (123, axis.rawValue), (132, phase.rawValue), (134, phase.rawValue),
            (135, Int64(Float(offset * sign).bitPattern)), (136, natural ? 1 : 0), (138, 3), (165, axis.rawValue),
        ]
        for (k, v) in integers { e.setIntegerValueField(field(k), value: v) }
        var doubles: [(UInt32, Double)] = [
            (119, asFloat(axis.rawValue)), (139, asFloat(axis.rawValue)),
            (120, asFloat(phase.rawValue)), (140, asFloat(phase.rawValue)), (124, offset * sign),
        ]
        if ended { doubles += [(129, velocity * sign), (130, velocity * sign)] }
        for (k, v) in doubles { e.setDoubleValueField(field(k), value: v) }

        guard var data = e.data as Data?,
              let at = data.range(of: Data([0x00, 0x01, 0x40, 0x6E]))?.lowerBound else { return nil }
        let hid = hidPayload(axis, offset: offset, velocity: ended ? velocity : nil, phase)
        data.insert(contentsOf: [0x00, UInt8(hid.count), 0x10, 0x6D] + hid, at: at)
        return CGEvent(withDataAllocator: nil, data: data as CFData)
    }

    static func dockSwipe(_ axis: DockAxis, offset: Double, velocity: Double = 0, _ phase: Phase, natural: Bool = true) {
        dockSwipeEvent(axis, offset: offset, velocity: velocity, phase, natural: natural)?.post(tap: .cgSessionEventTap)
    }

    /// IOHIDEvent 的序列化格式，小端
    private static func hidPayload(_ axis: DockAxis, offset: Double, velocity: Double?, _ phase: Phase) -> Data {
        var d = Data()
        func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func fixed(_ v: Double) { put(Int32(clamping: Int((v * 65536).rounded()))) }
        put(mach_absolute_time())
        put(UInt64(0x1_0000_07E7))                  // 发送设备
        put(UInt32(0)); put(UInt32(0))              // 选项、附加属性长度
        put(UInt32(velocity == nil ? 1 : 2))        // 事件个数
        put(UInt32(40)); put(UInt32(23))            // 长度、类型 DockSwipe
        put(UInt32(phase.rawValue) << 24); put(UInt32(0))
        fixed(0); fixed(0); fixed(0)                // 位移
        put(UInt32(0))
        put(UInt32(3 << 16) | UInt32(axis.rawValue))
        fixed(offset)
        if let velocity {
            put(UInt32(28)); put(UInt32(9)); put(UInt32(0)); put(UInt32(1)) // 子事件：速度
            fixed(velocity); fixed(velocity); fixed(0)
        }
        return d
    }

    /// 通过菜单栏时钟打开或关闭通知中心
    @discardableResult
    static func toggleNotificationCenter() -> Bool {
        func get(_ e: AXUIElement, _ k: String) -> CFTypeRef? {
            var v: CFTypeRef?
            return AXUIElementCopyAttributeValue(e, k as CFString, &v) == .success ? v : nil
        }
        func findClock(_ e: AXUIElement, depth: Int) -> AXUIElement? {
            if get(e, "AXIdentifier") as? String == "com.apple.menuextra.clock" { return e }
            guard depth < 4 else { return nil }
            for c in get(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
                if let found = findClock(c, depth: depth + 1) { return found }
            }
            return nil
        }
        // macOS 27 的时钟属于 MenuBarAgent，更早的版本属于控制中心
        for id in ["com.apple.MenuBarAgent", "com.apple.controlcenter"] {
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: id) {
                guard let bar = get(AXUIElementCreateApplication(app.processIdentifier), "AXExtrasMenuBar"),
                      let clock = findClock(bar as! AXUIElement, depth: 0) else { continue }
                return AXUIElementPerformAction(clock, kAXPressAction as CFString) == .success
            }
        }
        return false
    }
}
