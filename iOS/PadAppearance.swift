import SwiftUI
import UIKit

enum PadColor: String, CaseIterable, Identifiable {
    case black, white
    var id: Self { self }
    var title: String { self == .black ? "黑色" : "白色" }
    var color: Color { self == .black ? .black : .white }
    /// 让状态栏、文字和设置页与底色匹配
    var scheme: ColorScheme { self == .black ? .dark : .light }
}

/// 触控板方向，以手机顶部（灵动岛一侧）的朝向表示
enum PadOrientation: String, CaseIterable, Identifiable {
    case up, down, left, right
    var id: Self { self }
    var title: String {
        switch self {
        case .up: "朝上"
        case .down: "朝下"
        case .left: "朝左"
        case .right: "朝右"
        }
    }

    /// 全面屏 iPhone 的系统不支持倒置竖屏，所以朝下时界面仍是竖屏，由 isFlipped 把内容转 180°
    var mask: UIInterfaceOrientationMask {
        switch self {
        case .up, .down: .portrait
        case .left: .landscapeRight // 系统以 Home 键一侧命名，与顶部朝向相反
        case .right: .landscapeLeft
        }
    }

    var isFlipped: Bool { self == .down }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    private static var mask = UIInterfaceOrientationMask.portrait

    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask { Self.mask }

    static func lock(_ new: UIInterfaceOrientationMask) {
        guard new != mask else { return }
        mask = new
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows {
                var controller = window.rootViewController
                while let c = controller {
                    c.setNeedsUpdateOfSupportedInterfaceOrientations()
                    controller = c.presentedViewController
                }
            }
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: new)) { NSLog("旋转失败：%@", $0.localizedDescription) }
        }
    }
}
