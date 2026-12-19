import AppKit

/// 把消息变成系统鼠标事件，需要“辅助功能”权限
final class MouseInjector {
    private let source = CGEventSource(stateID: .hidSystemState)
    private var position: CGPoint?
    var naturalScroll = true
    private var activeSwipe: (kind: SwipeKind, progress: Double)?
    private var zooming = false
    private var rotating = false
    private var held: Set<MouseButton> = []
    var clicks = ClickCounter()
    private var scrollRemainder = CGVector.zero

    func handle(_ message: Message) {
        switch message {
        case .move(let dx, let dy): move(CGFloat(dx), CGFloat(dy))
        case .button(let b, let down): press(b, down)
        case .scroll(let phase, let dx, let dy): scroll(phase, CGFloat(dx), CGFloat(dy))
        case .swipe(let kind, let phase, let progress, let velocity):
            swipe(kind, phase, Double(progress), Double(velocity))
        case .zoom(let phase, let amount):
            zooming = phase == .began || phase == .changed
            SystemGestures.magnifyEvent(Double(amount), .init(phase))?.post(tap: .cgSessionEventTap)
        case .rotate(let phase, let degrees):
            rotating = phase == .began || phase == .changed
            SystemGestures.rotateEvent(degrees: Double(degrees), .init(phase))?.post(tap: .cgSessionEventTap)
        case .action(.smartZoom): SystemGestures.smartMagnifyEvent()?.post(tap: .cgSessionEventTap)
        case .action(.lookUp): lookUp()
        case .action(.notificationCenter): SystemGestures.toggleNotificationCenter()
        default: break
        }
    }

    /// 手机断开时收尾，避免按键或系统动画卡在一半
    func releaseAll() {
        for b in held { press(b, false) }
        if let s = activeSwipe { swipe(s.kind, .cancelled, s.progress, 0) }
        if zooming { handle(.zoom(.ended, 0)) }
        if rotating { handle(.rotate(.ended, 0)) }
    }

    private func swipe(_ kind: SwipeKind, _ phase: GesturePhase, _ progress: Double, _ velocity: Double) {
        let axis: SystemGestures.DockAxis = switch kind {
        case .horizontal: .horizontal
        case .vertical: .vertical
        case .pinch: .pinch
        }
        activeSwipe = phase == .began || phase == .changed ? (kind, progress) : nil
        SystemGestures.dockSwipe(axis, offset: progress, velocity: velocity, .init(phase), natural: naturalScroll)
    }

    /// 查词的系统快捷键 ⌃⌘D，作用于光标所在的词
    private func lookUp() {
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: source, virtualKey: 2, keyDown: down)
            e?.flags = [.maskCommand, .maskControl]
            e?.post(tap: .cghidEventTap)
        }
    }

    /// 系统会把光标取整，这里保留小数部分，慢速移动才不会丢步
    private func currentPosition() -> CGPoint {
        let actual = CGEvent(source: nil)?.location ?? .zero
        if let p = position, hypot(p.x - actual.x, p.y - actual.y) < 2 { return p }
        return actual
    }

    private func move(_ dx: CGFloat, _ dy: CGFloat) {
        let from = currentPosition()
        let to = clamp(CGPoint(x: from.x + dx, y: from.y + dy), from: from)
        position = to
        let (type, button): (CGEventType, CGMouseButton) =
            held.contains(.left) ? (.leftMouseDragged, .left)
            : held.contains(.right) ? (.rightMouseDragged, .right) : (.mouseMoved, .left)
        let e = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: to, mouseButton: button)
        e?.setIntegerValueField(.mouseEventDeltaX, value: Int64(dx.rounded()))
        e?.setIntegerValueField(.mouseEventDeltaY, value: Int64(dy.rounded()))
        e?.post(tap: .cghidEventTap)
    }

    private func clamp(_ p: CGPoint, from: CGPoint) -> CGPoint {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var n: UInt32 = 0
        CGGetActiveDisplayList(16, &ids, &n)
        let screens = ids.prefix(Int(n)).map(CGDisplayBounds)
        if screens.contains(where: { $0.contains(p) }) { return p }
        guard let s = screens.first(where: { $0.contains(from) }) ?? screens.first else { return p }
        return CGPoint(x: min(max(p.x, s.minX), s.maxX - 1), y: min(max(p.y, s.minY), s.maxY - 1))
    }

    private func press(_ b: MouseButton, _ down: Bool) {
        guard held.contains(b) != down else { return }
        let at = currentPosition()
        if down {
            held.insert(b)
            clicks.press(b, at: at, time: ProcessInfo.processInfo.systemUptime)
        } else {
            held.remove(b)
        }
        let type: CGEventType = b == .left ? (down ? .leftMouseDown : .leftMouseUp)
                                           : (down ? .rightMouseDown : .rightMouseUp)
        let e = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: at,
                        mouseButton: b == .left ? .left : .right)
        e?.setIntegerValueField(.mouseEventClickState, value: clicks.current)
        e?.post(tap: .cghidEventTap)
    }

    private func scroll(_ phase: ScrollPhase, _ dx: CGFloat, _ dy: CGFloat) {
        if phase == .began { scrollRemainder = .zero }
        let x = dx + scrollRemainder.dx, y = dy + scrollRemainder.dy
        let ix = x.rounded(.towardZero), iy = y.rounded(.towardZero)
        scrollRemainder = CGVector(dx: x - ix, dy: y - iy)
        let moving = phase == .changed || phase == .momentumChanged
        if moving, ix == 0, iy == 0 { return }
        let e = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2,
                        wheel1: Int32(iy), wheel2: Int32(ix), wheel3: 0)
        e?.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        // 数值对应 CGScrollPhase 与 CGMomentumScrollPhase
        let (scrollPhase, momentumPhase): (Int64, Int64)
        switch phase {
        case .began: (scrollPhase, momentumPhase) = (1, 0)
        case .changed: (scrollPhase, momentumPhase) = (2, 0)
        case .ended: (scrollPhase, momentumPhase) = (4, 0)
        case .momentumBegan: (scrollPhase, momentumPhase) = (0, 1)
        case .momentumChanged: (scrollPhase, momentumPhase) = (0, 2)
        case .momentumEnded: (scrollPhase, momentumPhase) = (0, 3)
        }
        e?.setIntegerValueField(.scrollWheelEventScrollPhase, value: scrollPhase)
        e?.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentumPhase)
        e?.post(tap: .cghidEventTap)
    }
}

private extension SystemGestures.Phase {
    init(_ p: GesturePhase) {
        switch p {
        case .began: self = .began
        case .changed: self = .changed
        case .ended: self = .ended
        case .cancelled: self = .cancelled
        }
    }
}
