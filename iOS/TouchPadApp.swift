import SwiftUI

@main
struct TouchPadApp: App {
    @UIApplicationDelegateAdaptor private var delegate: AppDelegate
    @StateObject private var model = PadModel()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView(model: model)
                .onChange(of: phase, initial: true) { _, new in
                    switch new {
                    case .active: model.enterForeground()
                    case .background: model.enterBackground()
                    default: break
                    }
                }
        }
    }
}

struct RootView: View {
    @ObservedObject var model: PadModel

    var body: some View {
        switch model.state {
        case .idle: ComputerList(model: model)
        case .connecting:
            VStack(spacing: 20) {
                ProgressView("正在连接 \(model.currentName)…")
                Button("取消") { model.disconnect() }
            }
        case .needsCode(let wrong): CodeEntry(model: model, wrong: wrong)
        case .connected, .reconnecting: PadView(model: model)
        }
    }
}

struct ComputerList: View {
    @ObservedObject var model: PadModel

    var body: some View {
        NavigationStack {
            List(model.computers) { c in
                Button { model.connect(c) } label: { Label(c.id, systemImage: "desktopcomputer") }
            }
            .overlay {
                if model.computers.isEmpty {
                    ContentUnavailableView {
                        Label("没有找到电脑", systemImage: "wifi")
                    } description: {
                        Text(model.browseProblem
                             ? "请在“设置 → 隐私与安全性 → 本地网络”中允许触控板访问。"
                             : "在电脑上打开“触控板接收端”，并连接到同一个 Wi-Fi。")
                    }
                }
            }
            .navigationTitle("选择电脑")
        }
    }
}

struct CodeEntry: View {
    @ObservedObject var model: PadModel
    let wrong: Bool
    @State private var code = ""
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("8 位配对码", text: $code)
                        .font(.system(.title2, design: .monospaced))
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .focused($focused)
                        .onChange(of: code) { _, new in code = PairingCode.normalize(new) }
                } footer: {
                    if wrong {
                        Text("配对码不正确，请重新输入。").foregroundStyle(.red)
                    } else {
                        Text("点击电脑菜单栏里的触控板图标查看配对码，只需输入一次。")
                    }
                }
                Button("连接") { model.submit(code: code) }
                    .disabled(code.count != PairingCode.length)
            }
            .navigationTitle(model.currentName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { model.disconnect() } } }
            .onAppear { focused = true }
        }
    }
}

struct PadView: View {
    @ObservedObject var model: PadModel
    @State private var showSettings = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            model.color.color
            TouchSurface(engine: model.engine)
            if model.state == .reconnecting {
                Text("正在重新连接…")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .allowsHitTesting(false)
            }
            Button { showSettings = true } label: {
                Image(systemName: "slider.horizontal.3")
                    .foregroundStyle(.primary.opacity(0.35))
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("设置")
            .padding(16)
        }
        .rotationEffect(.degrees(model.orientation.isFlipped ? 180 : 0))
        .ignoresSafeArea()
        .statusBarHidden()
        // 底边不延迟系统手势，否则底部横条无法自动隐藏
        .defersSystemGestures(on: [.top, .leading, .trailing])
        .persistentSystemOverlays(.hidden)
        .preferredColorScheme(model.color.scheme)
        .sheet(isPresented: $showSettings) {
            SettingsView(model: model)
                .rotationEffect(.degrees(model.orientation.isFlipped ? 180 : 0))
        }
    }
}

struct SettingsView: View {
    @ObservedObject var model: PadModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("触控板颜色", selection: $model.color) {
                        ForEach(PadColor.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("触控板颜色")
                }
                Section {
                    Picker("触控板方向", selection: $model.orientation) {
                        ForEach(PadOrientation.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("触控板方向")
                } footer: {
                    Text("手机顶部（灵动岛一侧）的朝向。")
                }
                Section("光标速度微调") { Slider(value: $model.settings.pointerSpeed, in: 0.4...2.5) }
                Section("滚动速度微调") { Slider(value: $model.settings.scrollSpeed, in: 0.4...2.5) }
                Section {
                    Toggle("点按震动", isOn: $model.haptics)
                } footer: {
                    Text("手势和滚动方向跟随电脑的触控板设置，在电脑上修改后会自动同步。")
                }
                Section { Button("断开连接", role: .destructive) { dismiss(); model.disconnect() } }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
    }
}
