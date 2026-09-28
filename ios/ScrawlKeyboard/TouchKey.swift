import SwiftUI
import UIKit

/// A clear, borderless touch target that reports press, release, and abandon separately, which
/// SwiftUI's `Button` cannot (it only reports a completed tap). Used for hold-to-talk and (in a
/// later task) delete-repeat.
struct TouchKey: UIViewRepresentable {
    var onPress: () -> Void
    var onRelease: () -> Void
    var onAbandon: () -> Void

    func makeUIView(context: Context) -> UIControl {
        let control = UIControl()
        control.backgroundColor = .clear
        context.coordinator.attach(to: control)
        return control
    }

    func updateUIView(_ uiView: UIControl, context: Context) {
        context.coordinator.key = self
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(key: self)
    }

    @MainActor
    final class Coordinator {
        var key: TouchKey
        private var isDown = false

        init(key: TouchKey) {
            self.key = key
        }

        func attach(to control: UIControl) {
            control.addTarget(self, action: #selector(down), for: .touchDown)
            control.addTarget(self, action: #selector(up), for: .touchUpInside)
            control.addTarget(self, action: #selector(abandon), for: [.touchUpOutside, .touchCancel])
        }

        @objc private func down() {
            guard !isDown else { return }
            isDown = true
            key.onPress()
        }

        @objc private func up() {
            guard isDown else { return }
            isDown = false
            key.onRelease()
        }

        @objc private func abandon() {
            guard isDown else { return }
            isDown = false
            key.onAbandon()
        }
    }
}
