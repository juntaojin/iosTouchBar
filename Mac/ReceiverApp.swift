import ApplicationServices
import ServiceManagement
import SwiftUI

@main
struct ReceiverApp: App {
    @StateObject private var model = ReceiverModel()

    var body: some Scene {
        MenuBarExtra {
            ReceiverMenu(model: model)
        } label: {
            Image(systemName: model.isConnected ? "rectangle.and.hand.point.up.left.filled" : "rectangle.and.hand.point.up.left")
        }
        .menuBarExtraStyle(.window)
    }
}

final class ReceiverModel: ObservableObject {
    @Published var status = PadServer.Status.starting
    @Published var code: String
    @Published var trusted = AXIsProcessTrusted()

    @Published var doubleClickInterval: Double {
        didSet {
            injector.clicks.interval = doubleClickInterval
            UserDefaults.standard.set(doubleClickInterval, forKey: "doubleClickInterval")
        }
    }

    @Published var opensAtLogin = SMAppService.mainApp.status == .enabled

    private let server: PadServer
    private let injector = MouseInjector()
    private var timer: Timer?

    var isConnected: Bool { if case .connected = status { true } else { false } }

    init() {
        #if DEBUG
        SelfTest.runIfRequested()
        GestureCapture.runIfRequested()
        #endif
        let d = UserDefaults.standard
        let salt = d.data(forKey: "salt") ?? .random(16)
        let code = d.string(forKey: "code") ?? PairingCode.random()
        d.set(salt, forKey: "salt")
        d.set(code, forKey: "code")
        self.code = code
        let interval = d.object(forKey: "doubleClickInterval") as? Double ?? ClickCounter.defaultInterval
        doubleClickInterval = interval
        injector.clicks.interval = interval
        server = PadServer(name: Host.current().localizedName ?? "Mac", salt: salt, code: code)
        server.onStatus = { [weak self] in self?.status = $0 }
        server.onMessage = { [injector] in injector.handle($0) }
        server.onDisconnect = { [injector] in injector.releaseAll() }
        syncTrackpad()
        server.start()
        if !trusted { requestAccess() }
        #if !DEBUG
        // 首次运行默认开启，之后以用户的选择为准
        if !d.bool(forKey: "loginItemConfigured") {
            d.set(true, forKey: "loginItemConfigured")
            setOpensAtLogin(true)
        }
        #endif
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            self?.syncTrackpad()
            let now = AXIsProcessTrusted()
            if self?.trusted != now { self?.trusted = now }
        }
    }

    /// 系统设置里的触控板选项变化后，自动同步到手机
    private func syncTrackpad() {
        let c = TrackpadPreferences.current()
        server.config = c
        injector.naturalScroll = c.naturalScroll
    }

    func requestAccess() {
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
    }

    func setOpensAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("登录项设置失败：%@", error.localizedDescription)
        }
        // 以系统的实际状态为准；用户可能需要在系统设置里批准
        opensAtLogin = SMAppService.mainApp.status == .enabled
        if on, SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }

    func resetCode() {
        code = PairingCode.random()
        UserDefaults.standard.set(code, forKey: "code")
        server.setCode(code)
    }

    func quit() {
        injector.releaseAll()
        NSApp.terminate(nil)
    }
}

struct ReceiverMenu: View {
    @ObservedObject var model: ReceiverModel

    private var statusText: String {
        switch model.status {
        case .starting: "正在启动…"
        case .waiting: "等待手机连接"
        case .connected(let phone): "已连接：\(phone)"
        case .failed(let reason): "无法监听网络：\(reason)"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(statusText, systemImage: model.isConnected ? "checkmark.circle.fill" : "iphone")
                .font(.headline)
            if !model.trusted {
                VStack(alignment: .leading, spacing: 6) {
                    Text("需要“辅助功能”权限才能控制光标。").foregroundStyle(.secondary)
                    Button("打开授权") { model.requestAccess() }
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("配对码").foregroundStyle(.secondary)
                Text(model.code.prefix(4) + " " + model.code.suffix(4))
                    .font(.system(.title, design: .monospaced).weight(.semibold))
                    .textSelection(.enabled)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("双击间隔：\(model.doubleClickInterval, format: .number.precision(.fractionLength(2))) 秒")
                    .foregroundStyle(.secondary)
                Slider(value: $model.doubleClickInterval, in: 0.15...0.5)
                    .accessibilityLabel("双击间隔")
            }
            Toggle("登录时自动启动", isOn: Binding(get: { model.opensAtLogin }, set: { model.setOpensAtLogin($0) }))
            Divider()
            HStack {
                Button("更换配对码") { model.resetCode() }
                Spacer()
                Button("退出") { model.quit() }
            }
        }
        .padding(16)
        .frame(width: 280)
    }
}
