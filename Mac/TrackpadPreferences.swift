import Foundation

/// 读取系统设置里的触控板选项
enum TrackpadPreferences {
    private static let builtIn = "com.apple.AppleMultitouchTrackpad"
    private static let bluetooth = "com.apple.driver.AppleBluetoothMultitouch.trackpad"

    static func current() -> TrackpadConfig {
        for d in [builtIn, bluetooth] { CFPreferencesAppSynchronize(d as CFString) }
        CFPreferencesAppSynchronize(kCFPreferencesAnyApplication)
        func value(_ key: String) -> Int? {
            for d in [builtIn, bluetooth] {
                if let n = CFPreferencesCopyAppValue(key as CFString, d as CFString) as? NSNumber { return n.intValue }
            }
            return nil
        }
        func global(_ key: String) -> Double? {
            (CFPreferencesCopyAppValue(key as CFString, kCFPreferencesAnyApplication) as? NSNumber)?.doubleValue
        }
        func fingers(three: String, four: String, five: String? = nil, fallback: Set<Int>) -> Set<Int> {
            var out: Set<Int> = []
            for (n, key) in [(3, three), (4, four), (5, five ?? "")] where !key.isEmpty {
                // 2 表示系统级手势；1 在横扫里是“在页面之间轻扫”，这里不处理
                if value(key).map({ $0 == 2 }) ?? fallback.contains(n) { out.insert(n) }
            }
            return out
        }

        var c = TrackpadConfig()
        // 系统滑块范围 0–3，1 对应手机端的基准速度；负数表示关闭了加速
        if let s = global("com.apple.trackpad.scaling"), s >= 0 { c.pointerSpeed = 0.4 + 0.6 * min(s, 3) }
        c.naturalScroll = global("com.apple.swipescrolldirection") ?? 1 != 0
        c.momentum = value("TrackpadMomentumScroll") ?? 1 != 0
        c.secondaryClick = value("TrackpadRightClick") ?? 1 != 0
        c.tapDrag = value("Dragging") ?? 0 != 0
        c.threeFingerDrag = value("TrackpadThreeFingerDrag") ?? 0 != 0
        c.zoom = value("TrackpadPinch") ?? 1 != 0
        c.rotate = value("TrackpadRotate") ?? 1 != 0
        c.smartZoom = value("TrackpadTwoFingerDoubleTapGesture") ?? 1 != 0
        c.lookUp = value("TrackpadThreeFingerTapGesture") ?? 0 != 0
        c.notificationCenter = value("TrackpadTwoFingerFromRightEdgeSwipeGesture") ?? 3 != 0
        c.horizontalSwipe = fingers(three: "TrackpadThreeFingerHorizSwipeGesture",
                                    four: "TrackpadFourFingerHorizSwipeGesture", fallback: [3, 4])
        c.verticalSwipe = fingers(three: "TrackpadThreeFingerVertSwipeGesture",
                                  four: "TrackpadFourFingerVertSwipeGesture", fallback: [3, 4])
        c.pinch = fingers(three: "", four: "TrackpadFourFingerPinchGesture",
                          five: "TrackpadFiveFingerPinchGesture", fallback: [4, 5])
        return c
    }
}
