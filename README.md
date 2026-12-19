# iosTouchPad

把 iPhone 当作电脑触控板。手机和电脑需要在同一个局域网内。

- `iOS/`：手机端
- `Mac/`：Mac 菜单栏接收端
- `Shared/`：协议、加密、手势识别
- `docs/PROTOCOL.md`：通信协议（Windows 接收端按此实现，尚未开发）

## 构建
1. 新建 `Config/Local.xcconfig`，写入 `DEVELOPMENT_TEAM = 你的 Team ID`
2. `xcodegen generate`
3. 打开 `iosTouchPad.xcodeproj`，运行 `TouchPadReceiver`（Mac）和 `TouchPad`（iPhone）

Mac 端首次运行需要授予“辅助功能”权限。

## 安装 Mac 接收端
```bash
xcodebuild build -project iosTouchPad.xcodeproj -scheme TouchPadReceiver -configuration Release -destination "generic/platform=macOS" -derivedDataPath build/dd
```
把 `build/dd/Build/Products/Release/TouchPadReceiver.app` 复制到 `/Applications`。首次运行会设为登录时自动启动，可在菜单里关闭。

## 手势
手势跟随 Mac 的“系统设置 → 触控板”，修改后自动同步到手机。支持：移动、轻点、右键、滚动、缩放、旋转、智能缩放、查词、三指拖移、切换桌面、调度中心、应用程序窗口、启动台、显示桌面、通知中心。

双击间隔不跟随系统，在 Mac 菜单栏图标里单独调节（默认 0.25 秒）。

## 系统手势自检
切换桌面等手势用的是 macOS 未公开的事件格式（见 `Mac/SystemGestures.swift`，已在 macOS 27.0 验证）。系统升级后如果失效，用 Debug 版自检：

```bash
open -n TouchPadReceiver.app --args --selftest /tmp/result.txt h- h+ v+ v- p+ p-
```

`--capture <文件> <秒数>` 可以录制真实触控板的手势事件，用于对照。
