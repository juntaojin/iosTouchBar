import XCTest

final class GestureTests: XCTestCase {
    private var out: [Message] = []
    private var e: GestureEngine!

    override func setUp() {
        out = []
        e = GestureEngine()
        e.send = { [unowned self] in out.append($0) }
    }

    private func p(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }
    private let down = Message.button(.left, down: true), up = Message.button(.left, down: false)

    func testTapClicksThenReleases() {
        e.began(1, at: p(0, 0), time: 0); e.ended(1, time: 0.08)
        XCTAssertEqual(out, [down])
        e.tick(time: 0.2); XCTAssertEqual(out, [down])
        e.tick(time: 0.3); XCTAssertEqual(out, [down, up])
    }

    func testDoubleTap() {
        e.began(1, at: p(0, 0), time: 0); e.ended(1, time: 0.05)
        e.began(2, at: p(0, 0), time: 0.15); e.ended(2, time: 0.2)
        e.tick(time: 0.5)
        XCTAssertEqual(out, [down, up, down, up])
    }

    func testTapThenDrag() {
        e.began(1, at: p(0, 0), time: 0); e.ended(1, time: 0.05)
        e.began(2, at: p(0, 0), time: 0.15)
        e.tick(time: 0.4)
        e.moved([2: p(10, 0)], time: 0.41); e.moved([2: p(20, 0)], time: 0.42)
        e.ended(2, time: 0.5)
        XCTAssertEqual(out.first, down)
        XCTAssertEqual(out.last, up)
        XCTAssertEqual(out.count, 3)
        guard case .move(let dx, _) = out[1] else { return XCTFail() }
        XCTAssertGreaterThan(dx, 0)
    }

    func testMoveDoesNotClick() {
        e.began(1, at: p(0, 0), time: 0)
        e.moved([1: p(10, 0)], time: 0.01); e.moved([1: p(20, 0)], time: 0.02)
        e.ended(1, time: 0.05); e.tick(time: 1)
        XCTAssertEqual(out.count, 1)
    }

    func testLongPressDoesNotClick() {
        e.began(1, at: p(0, 0), time: 0); e.ended(1, time: 0.6); e.tick(time: 1)
        XCTAssertEqual(out, [])
    }

    func testTwoFingerTapIsRightClick() {
        e.began(1, at: p(0, 0), time: 0); e.began(2, at: p(50, 0), time: 0.02)
        e.ended(1, time: 0.1); e.ended(2, time: 0.12)
        XCTAssertEqual(out, [.button(.right, down: true), .button(.right, down: false)])
    }

    private func flick() {
        e.began(1, at: p(0, 0), time: 0); e.began(2, at: p(50, 0), time: 0)
        for i in 1...6 {
            let y = Double(i) * 10
            e.moved([1: p(0, y), 2: p(50, y)], time: Double(i) * 0.016)
        }
        e.ended(1, time: 0.1); e.ended(2, time: 0.1)
    }

    func testScrollWithMomentumStops() {
        flick()
        XCTAssertEqual(out.first, .scroll(.began, dx: 0, dy: 0))
        guard case .scroll(.changed, let dx, let dy) = out[1] else { return XCTFail() }
        XCTAssertEqual(dx, 0); XCTAssertEqual(dy, 18, accuracy: 0.01)
        XCTAssertEqual(Array(out.suffix(2)), [.scroll(.ended, dx: 0, dy: 0), .scroll(.momentumBegan, dx: 0, dy: 0)])
        for i in 0..<400 { e.tick(time: 0.1 + Double(i) * 0.016) }
        XCTAssertEqual(out.last, .scroll(.momentumEnded, dx: 0, dy: 0))
    }

    func testTouchStopsMomentumWithoutClicking() {
        flick()
        e.began(3, at: p(0, 0), time: 0.2); e.ended(3, time: 0.25); e.tick(time: 1)
        XCTAssertEqual(out.last, .scroll(.momentumEnded, dx: 0, dy: 0))
    }

    func testResetReleasesButton() {
        e.began(1, at: p(0, 0), time: 0); e.ended(1, time: 0.05); e.reset()
        XCTAssertEqual(out, [down, up])
    }

    // MARK: 多指

    /// 让 n 根手指从 start 出发，按 path(手指序号, 进度 0–1) 的位移移动
    private func gesture(_ n: Int, from start: (Int) -> CGPoint, lift: Bool = true, t0: Double = 0,
                         _ path: (Int, Double) -> CGVector) {
        for i in 0..<n { e.began(i, at: start(i), time: t0 + Double(i) * 0.01) }
        for s in 1...20 {
            var pts: [Int: CGPoint] = [:]
            for i in 0..<n {
                let d = path(i, Double(s) / 20)
                pts[i] = CGPoint(x: start(i).x + d.dx, y: start(i).y + d.dy)
            }
            e.moved(pts, time: t0 + 0.05 + Double(s) * 0.01)
        }
        if lift { for i in 0..<n { e.ended(i, time: t0 + 0.26) } }
    }
    private func row(_ i: Int) -> CGPoint { p(200 + Double(i) * 60, 200) }

    func testFourFingerSwipes() {
        gesture(4, from: row) { _, t in CGVector(dx: -200 * t, dy: 0) }
        XCTAssertEqual(out.first, .swipe(.horizontal, .began, progress: -0.01, velocity: 0))
        guard case .swipe(.horizontal, .ended, let p, let v) = out.last else { return XCTFail() }
        XCTAssertLessThan(p, -0.2); XCTAssertLessThan(v, -0.5)
        out = []
        gesture(4, from: row, t0: 1) { _, t in CGVector(dx: 0, dy: -150 * t) }
        XCTAssertEqual(out.first, .swipe(.vertical, .began, progress: 0.01, velocity: 0))
        guard case .swipe(.vertical, .ended, let up, _) = out.last else { return XCTFail() }
        XCTAssertGreaterThan(up, 0.2)
        XCTAssertFalse(out.contains { if case .button = $0 { true } else { false } })
    }

    func testFourFingerPinch() {
        gesture(4, from: row) { i, t in CGVector(dx: (1.5 - Double(i)) * 40 * t, dy: 0) }
        XCTAssertEqual(out.first, .swipe(.pinch, .began, progress: -0.01, velocity: 0))
        guard case .swipe(.pinch, .ended, let p, _) = out.last else { return XCTFail() }
        XCTAssertLessThan(p, -0.5)
    }

    func testThreeFingerDragHoldsAcrossLift() {
        e.config.threeFingerDrag = true
        gesture(3, from: row) { _, t in CGVector(dx: 100 * t, dy: 0) }
        XCTAssertEqual(out.first, down)
        XCTAssertFalse(out.contains(up))
        gesture(3, from: row, t0: 0.4) { _, t in CGVector(dx: 100 * t, dy: 0) }
        e.tick(time: 0.7); XCTAssertFalse(out.contains(up))
        e.tick(time: 1.1)
        XCTAssertEqual(out.filter { $0 == down }.count, 1)
        XCTAssertEqual(out.last, up)
    }

    func testTapClicksInstantlyWhenTapDragIsOff() {
        e.config.threeFingerDrag = true; e.config.tapDrag = false
        e.began(1, at: p(0, 0), time: 0); e.ended(1, time: 0.05)
        XCTAssertEqual(out, [down, up])
    }

    func testDisabledSwipeDoesNothing() {
        gesture(3, from: row) { _, t in CGVector(dx: 100 * t, dy: 0) }
        XCTAssertEqual(out, [])
    }

    func testZoomAndRotate() {
        gesture(2, from: row) { i, t in CGVector(dx: (i == 0 ? -60 : 60) * t, dy: 0) }
        XCTAssertEqual(out.first, .zoom(.began, 0)); XCTAssertEqual(out.last, .zoom(.ended, 0))
        guard case .zoom(.changed, let z) = out[1] else { return XCTFail() }
        XCTAssertGreaterThan(z, 0)
        out = []
        gesture(2, from: row, t0: 1) { i, t in // 绕中心顺时针 60°
            let a = t * .pi / 3, r = i == 0 ? -30.0 : 30.0
            return CGVector(dx: r * cos(a) - r, dy: r * sin(a))
        }
        XCTAssertEqual(out.first, .rotate(.began, 0))
        guard case .rotate(.changed, let deg) = out[1] else { return XCTFail() }
        XCTAssertLessThan(deg, 0)
    }

    private func tap(_ n: Int, _ t: Double) {
        for i in 0..<n { e.began(i, at: row(i), time: t) }
        for i in 0..<n { e.ended(i, time: t + 0.06) }
    }

    func testTwoAndThreeFingerTaps() {
        e.config.smartZoom = true; e.config.lookUp = true
        tap(2, 0); XCTAssertEqual(out, [])
        e.tick(time: 0.4)
        XCTAssertEqual(out, [.button(.right, down: true), .button(.right, down: false)])
        out = []
        tap(2, 1); tap(2, 1.15); e.tick(time: 2)
        XCTAssertEqual(out, [.action(.smartZoom)])
        out = []
        tap(3, 3); XCTAssertEqual(out, [.action(.lookUp)])
    }

    func testRightEdgeOpensNotificationCenter() {
        e.config.notificationCenter = true; e.width = 800
        gesture(2, from: { self.p(740 + Double($0) * 45, 200) }) { _, t in CGVector(dx: -100 * t, dy: 0) }
        XCTAssertEqual(out, [.action(.notificationCenter)])
    }

    func testResetCancelsSwipe() {
        gesture(4, from: row, lift: false) { _, t in CGVector(dx: 200 * t, dy: 0) }
        e.reset()
        guard case .swipe(.horizontal, .cancelled, _, _) = out.last else { return XCTFail() }
    }
}
