import UIKit
import WebKit

@MainActor final class ConsoleTranscriptButton {
    struct Action: Decodable { let token, label: String }

    private let button = UIButton(type: .system)
    private weak var web: WKWebView?
    private let send: (String) -> Void
    var action: Action? { didSet { button.accessibilityLabel = action?.label; layout() } }
    var anchor: ConsoleHostedGlass.Placement.AnchoredBox? { didSet { layout() } }
    var native = false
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
        guard let web, let action else { button.isHidden = true; return }
        let rect: CGRect
        if native && !covered {
            rect = CGRect(x: web.bounds.midX - 22, y: web.bounds.maxY - 56, width: 44, height: 44)
        } else if !native, let anchor, anchor.token == action.token {
            let inset = web.scrollView.adjustedContentInset
            rect = anchor.rect.cgRect.offsetBy(dx: inset.left, dy: inset.top)
        } else { button.isHidden = true; return }
        button.frame = web.convert(rect, to: button.superview)
        button.isHidden = false
    }

    private func jump() {
        guard let web, Console.isPage(web.url), !button.isHidden, let action else { return }
        if native {
            if !covered { send(action.token) }
        } else if let anchor, anchor.token == action.token {
            let rect = anchor.rect.cgRect
            // Older Web bundles own placement. An overlay can cover the anchor
            // before WebKit's next layout message reaches UIKit.
            web.callAsyncJavaScript("""
                const hit = document.elementFromPoint(x, y)?.closest('[data-native-transcript-jump]');
                return hit?.dataset.nativeTranscriptJump === token && window.consoleTranscriptV1?.jumpToLatest(token);
                """, arguments: ["token": action.token, "x": rect.midX, "y": rect.midY],
                in: nil, in: .page, completionHandler: nil)
        }
    }
}
