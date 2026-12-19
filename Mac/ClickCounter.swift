import CoreGraphics
import Foundation

/// 判断连续点击是单击还是双击、三击
struct ClickCounter {
    static let defaultInterval = 0.25
    var interval = defaultInterval
    private var last: (button: MouseButton, time: TimeInterval, at: CGPoint, count: Int64)?

    init(interval: Double = defaultInterval) { self.interval = interval }

    var current: Int64 { last?.count ?? 1 }

    mutating func press(_ b: MouseButton, at p: CGPoint, time: TimeInterval) {
        var count: Int64 = 1
        if let l = last, l.button == b, time - l.time <= interval,
           hypot(l.at.x - p.x, l.at.y - p.y) < 5 { count = l.count + 1 }
        last = (b, time, p, count)
    }
}
