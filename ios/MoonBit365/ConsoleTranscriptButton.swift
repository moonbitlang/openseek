import UIKit
import WebKit

@MainActor final class ConsoleTranscriptButton {
    struct Action: Decodable { let token, label: String }

    private let button = UIButton(type: .system)
    private weak var web: WKWebView?
    private let send: (String) -> Void
    var action: Action? { didSet { button.accessibilityLabel = action?.label; layout() } }
    var covered = false

    init(web: WKWebView, container: UIView, send: @escaping (String) -> Void) {
        self.web = web
        self.send = send
        var config: UIButton.Configuration
        if #available(iOS 26.0, *) { config = .glass() } else { config = .tinted() }
        config.image = UIImage(systemName: "arrow.down")
        config.cornerStyle = .capsule
        config.baseForegroundColor = .label
        config.contentInsets = .zero
        button.configuration = config
        button.accessibilityIdentifier = "conversation.jumpLatest"
        button.isHidden = true
        button.addAction(UIAction { [weak self] _ in self?.jump() }, for: .primaryActionTriggered)
        container.addSubview(button)
    }

    var style: UIUserInterfaceStyle {
        get { button.overrideUserInterfaceStyle }
        set { button.overrideUserInterfaceStyle = newValue }
    }

    func layout() {
        guard let web, action != nil, !covered else { button.isHidden = true; return }
        let rect = CGRect(x: web.bounds.midX - 22, y: web.bounds.maxY - 56, width: 44, height: 44)
        button.frame = web.convert(rect, to: button.superview)
        button.isHidden = false
    }

    private func jump() {
        guard !button.isHidden, let action else { return }
        send(action.token)
    }
}
