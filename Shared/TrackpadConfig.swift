import Foundation

/// 电脑端的触控板设置，由电脑发给手机，手机照此识别手势
struct TrackpadConfig: Codable, Equatable {
    /// 光标速度倍率，1 为系统默认
    var pointerSpeed = 1.0
    var naturalScroll = true
    var momentum = true
    /// 双指轻点为右键
    var secondaryClick = true
    /// 轻点后按住拖拽
    var tapDrag = true
    var threeFingerDrag = false
    var zoom = true
    var rotate = true
    /// 双指轻点两下
    var smartZoom = false
    /// 三指轻点
    var lookUp = false
    /// 双指从右边缘滑入
    var notificationCenter = false
    /// 触发横向、纵向轻扫和捏合的手指数
    var horizontalSwipe: Set<Int> = [4]
    var verticalSwipe: Set<Int> = [4]
    var pinch: Set<Int> = [4, 5]
}
