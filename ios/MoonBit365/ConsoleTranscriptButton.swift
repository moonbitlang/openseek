import UIKit

@MainActor final class ConsoleTranscriptButton {
    struct Action: Decodable { let token, label: String }

    private let button = UIButton(type: .system)
    private let send: (String) -> Void
    var action: Action? {
        didSet {
            button.accessibilityLabel = action?.label
            updateVisibility()
        }
    }
    var covered = false { didSet { updateVisibility() } }

    init(web: UIView, container: UIView, send: @escaping (String) -> Void) {
        self.send = send
        button.configuration = .consoleIcon(UIImage(systemName: "arrow.down"))
        button.accessibilityIdentifier = "conversation.jumpLatest"
        button.isHidden = true
        button.addAction(UIAction { [weak self] _ in self?.jump() }, for: .primaryActionTriggered)
        button.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(button)
        NSLayoutConstraint.activate([
            button.centerXAnchor.constraint(equalTo: web.centerXAnchor),
            button.bottomAnchor.constraint(equalTo: web.bottomAnchor, constant: -12),
            button.widthAnchor.constraint(equalToConstant: 44),
            button.heightAnchor.constraint(equalTo: button.widthAnchor)
        ])
    }

    var style: UIUserInterfaceStyle {
        get { button.overrideUserInterfaceStyle }
        set { button.overrideUserInterfaceStyle = newValue }
    }

    private func updateVisibility() {
        button.isHidden = covered || action == nil
    }

    private func jump() {
        guard !button.isHidden, let action else { return }
        send(action.token)
    }
}
