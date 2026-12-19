import CoreGraphics
import Foundation

/// 把原始触点转换成鼠标和手势消息。不依赖 UIKit，时间由外部传入，便于测试。
final class GestureEngine {
    /// 手机上的微调，叠加在电脑设置之上
    struct Settings: Equatable {
        var pointerSpeed = 1.0
        var scrollSpeed = 1.0
    }

    var settings = Settings()
    var config = TrackpadConfig()
    /// 触控区宽度，用于识别右边缘
    var width = Double.infinity
    var send: (Message) -> Void = { _ in }
    var onTap: () -> Void = {}

    // MARK: 手感参数

    private let tapMaxDuration = 0.25
    private let tapSlop = 6.0
    private let moveSlop = 2.5
    /// 轻点后左键保持按下的时间；期间再次触摸可变成拖拽
    private let tapHold = 0.18
    /// 三指拖移抬手后，多久之内放回手指可以继续拖
    private let dragHold = 0.3
    /// 双指轻点后等待第二次轻点的时间
    private let smartZoomWait = 0.25
    /// 减到单指后，多久才允许重新移动光标
    private let rearmDelay = 0.15
    /// 手指不会同时落下，多指手势要等手指到齐再判定
    private let settleTwo = 0.03, settleMany = 0.07
    private let momentumTau = 0.4
    private let edgeWidth = 36.0
    /// 完成一整屏横向、纵向轻扫对应的距离
    private let swipeLength = (horizontal: 500.0, vertical: 350.0)

    // MARK: 状态

    private struct Finger { var start: CGPoint; var last: CGPoint }
    private enum Mode: Equatable {
        case undecided, pointing, dragging, scrolling, zooming, rotating, swiping(SwipeKind), ignored
    }
    /// 上一次触摸留下的、仍按着的左键
    private enum HeldOver { case none, tap, drag }

    private var fingers: [Int: Finger] = [:]
    private var mode = Mode.undecided
    private var maxFingers = 0
    private var sessionStart = 0.0
    private var lastLanding = 0.0
    private var tapAllowed = true
    private var rearmAt = 0.0
    private var lastMoveTime = 0.0
    private var speed = 0.0

    private var leftDown = false
    private var pendingRelease: (at: Double, kind: HeldOver)?
    private var heldOver = HeldOver.none
    private var pendingRightAt: Double?

    private var scrollSamples: [(t: Double, dx: Double, dy: Double)] = []
    private var momentum: (vx: Double, vy: Double, t: Double)?

    private var baseSpan = 1.0
    private var lastSpan = 1.0
    private var lastAngle = 0.0
    private var progress = 0.0
    private var progressSamples: [(t: Double, p: Double)] = []

    // MARK: 输入

    func began(_ id: Int, at p: CGPoint, time: Double) {
        if fingers.isEmpty { startSession(time) }
        fingers[id] = Finger(start: p, last: p)
        maxFingers = max(maxFingers, fingers.count)
        lastLanding = time
        let n = fingers.count
        guard n > 1 else { return }
        if heldOver == .tap { releaseHeldOver() }
        switch mode {
        case .undecided: break
        case .dragging, .swiping, .ignored: return // 已经确定的手势不受多出来的手指影响
        case .pointing, .scrolling, .zooming, .rotating:
            finishTwoFinger(time: time, withMomentum: false)
            tapAllowed = false
            mode = .undecided
        }
        restartFromHere()
    }

    /// 同一帧里移动的所有触点一起传入
    func moved(_ points: [Int: CGPoint], time: Double) {
        var delta = CGVector.zero
        for (id, p) in points {
            guard let f = fingers[id] else { continue }
            delta.dx += p.x - f.last.x
            delta.dy += p.y - f.last.y
            fingers[id]!.last = p
        }
        guard !fingers.isEmpty else { return }
        delta.dx /= Double(fingers.count)
        delta.dy /= Double(fingers.count)
        if fingers.values.contains(where: { travel($0) > tapSlop }) { tapAllowed = false }

        switch mode {
        case .undecided: decide(time)
        case .pointing, .dragging: point(delta, time: time)
        case .scrolling: scroll(delta, time: time)
        case .zooming:
            let s = span()
            send(.zoom(.changed, Float(s / lastSpan - 1)))
            lastSpan = s
        case .rotating:
            let a = angle()
            // 屏幕 y 轴向下，角度增大是顺时针
            send(.rotate(.changed, Float(-wrap(a - lastAngle) * 180 / .pi)))
            lastAngle = a
        case .swiping(let kind):
            progress = measure(kind)
            progressSamples.append((time, progress))
            progressSamples.removeAll { time - $0.t > 0.08 }
            send(.swipe(kind, .changed, progress: Float(progress), velocity: 0))
        case .ignored: break
        }
    }

    func ended(_ id: Int, time: Double, cancelled: Bool = false) {
        guard fingers[id] != nil else { return }
        if cancelled { tapAllowed = false }
        switch mode {
        case .scrolling, .zooming, .rotating:
            finishTwoFinger(time: time, withMomentum: !cancelled)
            mode = .undecided
        case .swiping(let kind):
            let first = progressSamples.first { time - $0.t <= 0.08 }
            let v = first.map { (progress - $0.p) / max(time - $0.t, 0.016) } ?? 0
            send(.swipe(kind, cancelled ? .cancelled : .ended, progress: Float(progress), velocity: Float(v)))
            mode = .ignored
        default: break
        }
        fingers[id] = nil
        guard fingers.isEmpty else {
            rearmAt = time + rearmDelay
            restartFromHere()
            return
        }
        endSession(time)
    }

    /// 每个显示帧调用一次，处理延迟松键、延迟右键和惯性滚动
    func tick(time: Double) {
        if let p = pendingRelease, time >= p.at { pendingRelease = nil; setLeft(false) }
        if let at = pendingRightAt, time >= at, fingers.isEmpty { flushRightClick() }
        guard var m = momentum, time > m.t else { return }
        let dt = min(time - m.t, 0.05)
        let decay = exp(-dt / momentumTau)
        emitScroll(.momentumChanged, dx: m.vx * dt, dy: m.vy * dt)
        m = (m.vx * decay, m.vy * decay, time)
        momentum = m
        if hypot(m.vx, m.vy) < 15 { stopMomentum() }
    }

    /// 断线或进入后台时调用
    func reset() {
        finishTwoFinger(time: 0, withMomentum: false)
        if case .swiping(let k) = mode { send(.swipe(k, .cancelled, progress: Float(progress), velocity: 0)) }
        fingers = [:]
        mode = .undecided
        pendingRelease = nil
        pendingRightAt = nil
        heldOver = .none
        stopMomentum()
        setLeft(false)
    }

    // MARK: 一次触摸的开始与结束

    private func startSession(_ time: Double) {
        mode = .undecided
        maxFingers = 0
        sessionStart = time
        tapAllowed = true
        rearmAt = 0
        speed = 0
        lastMoveTime = time
        heldOver = .none
        if momentum != nil { stopMomentum(); tapAllowed = false }
        if let p = pendingRelease {
            pendingRelease = nil
            if time < p.at { heldOver = p.kind } else { setLeft(false) }
        }
    }

    private func endSession(_ time: Double) {
        if mode == .dragging {
            if maxFingers >= 3 { pendingRelease = (time + dragHold, .drag) } else { setLeft(false) }
            return
        }
        releaseHeldOver()
        guard tapAllowed, mode != .ignored, time - sessionStart <= tapMaxDuration else {
            flushRightClick()
            return
        }
        if maxFingers != 2 { flushRightClick() }
        switch maxFingers {
        case 1:
            setLeft(true)
            // 没有其他拖拽方式时保留轻点拖拽，否则手机上无法拖动
            if config.tapDrag || !config.threeFingerDrag { pendingRelease = (time + tapHold, .tap) } else { setLeft(false) }
        case 2 where config.smartZoom && pendingRightAt != nil:
            pendingRightAt = nil
            send(.action(.smartZoom))
        case 2 where config.secondaryClick || config.smartZoom:
            pendingRightAt = time + smartZoomWait
            if !config.smartZoom { flushRightClick() }
        case 3 where config.lookUp: send(.action(.lookUp))
        default: return
        }
        onTap()
    }

    private func flushRightClick() {
        guard pendingRightAt != nil else { return }
        pendingRightAt = nil
        guard config.secondaryClick else { return }
        send(.button(.right, down: true))
        send(.button(.right, down: false))
    }

    private func releaseHeldOver() {
        guard heldOver != .none else { return }
        heldOver = .none
        setLeft(false)
    }

    private func restartFromHere() { for k in fingers.keys { fingers[k]!.start = fingers[k]!.last } }

    // MARK: 判定手势

    private func decide(_ time: Double) {
        switch fingers.count {
        case 1:
            guard time >= rearmAt, travel(fingers.values.first!) > moveSlop else { return }
            enter(heldOver == .tap ? .dragging : .pointing, time)
        case 2: decideTwo(time)
        case let n: decideMany(n, time)
        }
    }

    private func decideTwo(_ time: Double) {
        guard time - lastLanding >= settleTwo else { return }
        let f = Array(fingers.values)
        let a = CGVector(dx: f[0].last.x - f[0].start.x, dy: f[0].last.y - f[0].start.y)
        let b = CGVector(dx: f[1].last.x - f[1].start.x, dy: f[1].last.y - f[1].start.y)
        let la = hypot(a.dx, a.dy), lb = hypot(b.dx, b.dy)
        let centroid = CGVector(dx: (a.dx + b.dx) / 2, dy: (a.dy + b.dy) / 2)
        let sameWay = a.dx * b.dx + a.dy * b.dy > 0.3 * la * lb

        if (sameWay && min(la, lb) > 1 && max(la, lb) > moveSlop) || hypot(centroid.dx, centroid.dy) > 14 {
            if config.notificationCenter, centroid.dx < 0, abs(centroid.dx) > abs(centroid.dy),
               f.contains(where: { $0.start.x > width - edgeWidth }) {
                enter(.ignored, time)
                send(.action(.notificationCenter))
            } else {
                enter(.scrolling, time)
            }
            return
        }
        let s0 = max(distance(f[0].start, f[1].start), 1)
        let stretch = abs(span() - s0) / 2
        let a0 = atan2(f[1].start.y - f[0].start.y, f[1].start.x - f[0].start.x)
        let a1 = atan2(f[1].last.y - f[0].last.y, f[1].last.x - f[0].last.x)
        let twist = abs(wrap(a1 - a0)) * s0 / 2
        guard max(stretch, twist) > 7 else { return }
        if stretch >= twist { enter(config.zoom ? .zooming : .ignored, time) }
        else { enter(config.rotate ? .rotating : .ignored, time) }
    }

    private func decideMany(_ n: Int, _ time: Double) {
        guard time - lastLanding >= settleMany else { return }
        let c = shift()
        let r0 = radius(\.start), r1 = radius(\.last)
        let moved = hypot(c.dx, c.dy), stretch = abs(r1 - r0)
        guard max(moved, stretch) > 5 else { return }
        if n == 3, config.threeFingerDrag { enter(.dragging, time); return }
        if n >= 4, stretch > moved {
            enter(config.pinch.contains(n) ? .swiping(.pinch) : .ignored, time)
        } else if abs(c.dx) > abs(c.dy) {
            enter(config.horizontalSwipe.contains(n) ? .swiping(.horizontal) : .ignored, time)
        } else {
            enter(config.verticalSwipe.contains(n) ? .swiping(.vertical) : .ignored, time)
        }
    }

    private func enter(_ new: Mode, _ time: Double) {
        flushRightClick()
        tapAllowed = false
        if new == .dragging { heldOver = .none; setLeft(true) } else { releaseHeldOver() }
        mode = new
        lastMoveTime = time
        var direction = 0.0
        if case .swiping(let kind) = new {
            baseSpan = max(radius(\.start), 1)
            direction = measure(kind) < 0 ? -1 : 1
        }
        restartFromHere() // 丢弃越过阈值的那一段，避免跳动
        switch new {
        case .scrolling:
            scrollSamples = []
            send(.scroll(.began, dx: 0, dy: 0))
        case .zooming:
            lastSpan = span()
            send(.zoom(.began, 0))
        case .rotating:
            lastAngle = angle()
            send(.rotate(.began, 0))
        case .swiping(let kind):
            baseSpan = max(radius(\.last), 1)
            // 开始事件必须带方向：macOS 在这一刻区分上滑和下滑，收到 0 会忽略整个手势
            progress = direction * 0.01
            progressSamples = [(time, progress)]
            send(.swipe(kind, .began, progress: Float(progress), velocity: 0))
        default: break
        }
    }

    /// 结束滚动、缩放或旋转；其他状态下不做事
    private func finishTwoFinger(time: Double, withMomentum: Bool) {
        switch mode {
        case .scrolling: endScroll(time: time, withMomentum: withMomentum && config.momentum)
        case .zooming: send(.zoom(.ended, 0))
        case .rotating: send(.rotate(.ended, 0))
        default: break
        }
    }

    // MARK: 几何

    private func distance(_ a: CGPoint, _ b: CGPoint) -> Double { hypot(a.x - b.x, a.y - b.y) }
    private func travel(_ f: Finger) -> Double { distance(f.start, f.last) }
    private func wrap(_ a: Double) -> Double { atan2(sin(a), cos(a)) }

    /// 字典顺序不固定，按 id 排序保证角度连续
    private func pair() -> (CGPoint, CGPoint) {
        let k = fingers.keys.sorted()
        return (fingers[k[0]]!.last, fingers[k[1]]!.last)
    }

    private func span() -> Double { let (a, b) = pair(); return max(distance(a, b), 1) }
    private func angle() -> Double { let (a, b) = pair(); return atan2(b.y - a.y, b.x - a.x) }

    private func shift() -> CGVector {
        let n = Double(fingers.count)
        return CGVector(dx: fingers.values.reduce(0) { $0 + $1.last.x - $1.start.x } / n,
                        dy: fingers.values.reduce(0) { $0 + $1.last.y - $1.start.y } / n)
    }

    private func radius(_ key: KeyPath<Finger, CGPoint>) -> Double {
        let p = fingers.values.map { $0[keyPath: key] }, n = Double(p.count)
        let c = CGPoint(x: p.reduce(0) { $0 + $1.x } / n, y: p.reduce(0) { $0 + $1.y } / n)
        return p.reduce(0) { $0 + distance($1, c) } / n
    }

    private func measure(_ kind: SwipeKind) -> Double {
        switch kind {
        case .horizontal: return shift().dx / swipeLength.horizontal
        case .vertical: return -shift().dy / swipeLength.vertical
        case .pinch: return log(max(radius(\.last), 1) / baseSpan) * 1.6
        }
    }

    // MARK: 输出

    private func setLeft(_ down: Bool) {
        guard leftDown != down else { return }
        leftDown = down
        send(.button(.left, down: down))
    }

    private func point(_ d: CGVector, time: Double) {
        let dt = min(max(time - lastMoveTime, 0.004), 0.1)
        lastMoveTime = time
        speed += (hypot(d.dx, d.dy) / dt - speed) * 0.5
        // 慢速精细、快速放大：40 点/秒以下 0.7 倍，1200 点/秒以上 3.2 倍
        let t = min(max((speed - 40) / 1160, 0), 1)
        let gain = settings.pointerSpeed * config.pointerSpeed * (0.7 + 2.5 * t * (2 - t))
        guard d != .zero else { return }
        send(.move(dx: Float(d.dx * gain), dy: Float(d.dy * gain)))
    }

    private func scroll(_ d: CGVector, time: Double) {
        scrollSamples.append((time, d.dx, d.dy))
        scrollSamples.removeAll { time - $0.t > 0.08 }
        emitScroll(.changed, dx: d.dx, dy: d.dy)
    }

    private func emitScroll(_ phase: ScrollPhase, dx: Double, dy: Double) {
        let k = settings.scrollSpeed * 1.8 * (config.naturalScroll ? 1 : -1)
        send(.scroll(phase, dx: Float(dx * k), dy: Float(dy * k)))
    }

    private func endScroll(time: Double, withMomentum: Bool) {
        send(.scroll(.ended, dx: 0, dy: 0))
        let recent = scrollSamples.filter { time - $0.t <= 0.08 }
        scrollSamples = []
        guard withMomentum, recent.count > 1 else { return }
        let span = max(time - recent[0].t, 0.016)
        // 第一个样本的位移发生在 span 之前，不计入
        let vx = recent.dropFirst().reduce(0) { $0 + $1.dx } / span
        let vy = recent.dropFirst().reduce(0) { $0 + $1.dy } / span
        guard hypot(vx, vy) > 120 else { return }
        momentum = (vx, vy, time)
        send(.scroll(.momentumBegan, dx: 0, dy: 0))
    }

    private func stopMomentum() {
        guard momentum != nil else { return }
        momentum = nil
        send(.scroll(.momentumEnded, dx: 0, dy: 0))
    }
}
