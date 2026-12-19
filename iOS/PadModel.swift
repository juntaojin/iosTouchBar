import Network
import SwiftUI

final class PadModel: ObservableObject {
    struct Computer: Identifiable, Equatable { let id: String; let endpoint: NWEndpoint }

    @Published var computers: [Computer] = []
    @Published var state = PadClient.State.idle
    @Published var browseProblem = false
    @Published var settings: GestureEngine.Settings { didSet { save(); engine.settings = settings } }
    @Published var haptics: Bool { didSet { UserDefaults.standard.set(haptics, forKey: "haptics") } }

    @Published var color: PadColor { didSet { UserDefaults.standard.set(color.rawValue, forKey: "padColor") } }
    @Published var orientation: PadOrientation {
        didSet {
            UserDefaults.standard.set(orientation.rawValue, forKey: "padOrientation")
            engine.reset()
            updateOrientation()
        }
    }

    let engine = GestureEngine()
    private let client = PadClient(phoneName: UIDevice.current.name, store: KeychainStore())
    private let impact = UIImpactFeedbackGenerator(style: .light)
    private var browser: NWBrowser?
    private var autoConnectName = UserDefaults.standard.string(forKey: "lastComputer")
    private(set) var currentName = ""

    init() {
        let d = UserDefaults.standard
        d.register(defaults: ["pointer": 1.0, "scroll": 1.0, "haptics": true])
        settings = .init(pointerSpeed: d.double(forKey: "pointer"), scrollSpeed: d.double(forKey: "scroll"))
        haptics = d.bool(forKey: "haptics")
        color = d.string(forKey: "padColor").flatMap(PadColor.init) ?? .black
        orientation = d.string(forKey: "padOrientation").flatMap(PadOrientation.init) ?? .left
        engine.settings = settings
        engine.send = { [client] in client.send($0) }
        engine.onTap = { [weak self] in if self?.haptics == true { self?.impact.impactOccurred() } }
        client.onConfig = { [engine] in engine.config = $0 }
        client.onState = { [weak self] in self?.changed($0) }
    }

    private func save() {
        let d = UserDefaults.standard
        d.set(settings.pointerSpeed, forKey: "pointer")
        d.set(settings.scrollSpeed, forKey: "scroll")
    }

    private func changed(_ new: PadClient.State) {
        if case .connected = new {
            UserDefaults.standard.set(currentName, forKey: "lastComputer")
            UIApplication.shared.isIdleTimerDisabled = true
        } else {
            engine.reset()
            UIApplication.shared.isIdleTimerDisabled = false
        }
        state = new
        updateOrientation()
    }

    /// 只有触控板界面用所选方向，其他界面一律竖屏
    private func updateOrientation() {
        switch state {
        case .connected, .reconnecting: AppDelegate.lock(orientation.mask)
        default: AppDelegate.lock(.portrait)
        }
    }

    func connect(_ c: Computer) {
        autoConnectName = nil
        currentName = c.id
        client.connect(to: c.endpoint)
    }

    func submit(code: String) { client.submit(code: code) }

    func disconnect() {
        engine.reset()
        client.disconnect()
    }

    func enterBackground() {
        engine.reset()
        client.suspend()
        browser?.cancel()
        browser = nil
    }

    func enterForeground() {
        if browser == nil { browse() }
        client.resume()
    }

    private func browse() {
        let b = NWBrowser(for: .bonjour(type: padServiceType, domain: nil), using: NWParameters())
        b.stateUpdateHandler = { [weak self] state in
            switch state {
            case .waiting, .failed: self?.browseProblem = true
            case .ready: self?.browseProblem = false
            default: break
            }
        }
        b.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self else { return }
            self.computers = results.compactMap {
                guard case .service(let name, _, _, _) = $0.endpoint else { return nil }
                return Computer(id: name, endpoint: $0.endpoint)
            }.sorted { $0.id < $1.id }
            if self.state == .idle, let c = self.computers.first(where: { $0.id == self.autoConnectName }) {
                self.connect(c)
            }
        }
        browser = b
        b.start(queue: .main)
    }
}
