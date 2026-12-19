import SwiftUI
import UIKit

struct TouchSurface: UIViewRepresentable {
    let engine: GestureEngine
    func makeUIView(context: Context) -> TouchView { TouchView(engine: engine) }
    func updateUIView(_ view: TouchView, context: Context) {}
}

final class TouchView: UIView {
    private let engine: GestureEngine
    private var link: CADisplayLink?

    init(engine: GestureEngine) {
        self.engine = engine
        super.init(frame: .zero)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
        isAccessibilityElement = true
        accessibilityLabel = "触控板"
        accessibilityTraits = .allowsDirectInteraction
    }

    required init?(coder: NSCoder) { fatalError() }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        link?.invalidate()
        link = nil
        guard window != nil else { engine.reset(); return }
        let l = CADisplayLink(target: self, selector: #selector(tick))
        l.add(to: .main, forMode: .common)
        link = l
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        engine.width = bounds.width
    }

    /// 关闭系统的三指撤销、拷贝手势
    override var editingInteractionConfiguration: UIEditingInteractionConfiguration { .none }

    @objc private func tick() { engine.tick(time: CACurrentMediaTime()) }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches { engine.began(t.hash, at: t.location(in: self), time: t.timestamp) }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let time = touches.first?.timestamp else { return }
        engine.moved(Dictionary(touches.map { ($0.hash, $0.location(in: self)) }, uniquingKeysWith: { $1 }), time: time)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches { engine.ended(t.hash, time: t.timestamp) }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches { engine.ended(t.hash, time: t.timestamp, cancelled: true) }
    }
}
