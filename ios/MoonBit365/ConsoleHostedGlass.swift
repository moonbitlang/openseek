import UIKit
import WebKit

/// Glass for the controls whose position and contents are owned by the web page.
@MainActor final class ConsoleHostedGlass {
    struct JumpAction: Decodable {
        let token, label: String
    }

    struct Placement: Decodable {
        struct Box: Decodable {
            let x, y, width, height: CGFloat
            var cgRect: CGRect { CGRect(x: x, y: y, width: width, height: height) }
        }
        struct AnchoredBox: Decodable {
            let token: String
            let rect: Box
        }
        let theme: String
        let file: Box?
        let jump, transfer: AnchoredBox?
    }

    private weak var web: WKWebView?
    private let file: UIVisualEffectView
    private let jump = UIButton(type: .system)
    private let transfer = UIView()
    private let backdrop = UIImageView()
    private var openingBackdrop: (token: String, image: UIImage)?
    private var placement: Placement?
    var jumpAction: JumpAction? {
        didSet {
            jump.accessibilityLabel = jumpAction?.label
            layout()
        }
    }
    private(set) var canvasColor: UIColor?

    @available(iOS 26.0, *)
    init(web: WKWebView, container: UIView) {
        self.web = web
        func glass(_ id: String, radius: CGFloat) -> UIVisualEffectView {
            let view = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
            view.cornerConfiguration = .uniformCorners(radius: .fixed(radius))
            view.accessibilityIdentifier = id
            view.isUserInteractionEnabled = false
            return view
        }
        file = glass("files.toolbar.glass", radius: 16)
        transfer.clipsToBounds = true
        transfer.layer.cornerRadius = 22
        transfer.isUserInteractionEnabled = false
        transfer.backgroundColor = .systemBackground
        // Soften transcript text behind the form while retaining its colors under the glass.
        backdrop.alpha = 0.5
        let dim = UIView()
        dim.backgroundColor = UIColor.black.withAlphaComponent(0.5)
        transfer.addSubview(backdrop)
        let panel = glass("transfer.glass", radius: 22)
        for layer in [dim, panel] {
            layer.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            layer.frame = transfer.bounds
            transfer.addSubview(layer)
        }
        for surface in [file, transfer] {
            surface.isHidden = true
            surface.accessibilityElementsHidden = true
            container.insertSubview(surface, belowSubview: web)
        }
        var config = UIButton.Configuration.glass()
        config.image = UIImage(systemName: "arrow.down")
        config.cornerStyle = .capsule
        config.baseForegroundColor = .label
        config.contentInsets = .zero
        jump.configuration = config
        jump.accessibilityIdentifier = "conversation.jumpLatest"
        jump.isHidden = true
        jump.addAction(UIAction { [weak self] _ in
            self?.jumpToLatest()
        }, for: .primaryActionTriggered)
        container.addSubview(jump)
    }

    private var jumpAnchor: Placement.AnchoredBox? {
        guard let anchor = placement?.jump, anchor.token == jumpAction?.token else { return nil }
        return anchor
    }

    private func jumpToLatest() {
        guard let web, Console.isPage(web.url), let anchor = jumpAnchor else { return }
        let rect = anchor.rect.cgRect
        // Recheck the displayed position in WebKit at tap time. An overlay may
        // already cover it while the next layout message is still in flight.
        web.callAsyncJavaScript("""
            const hit = document.elementFromPoint(x, y)?.closest('[data-native-transcript-jump]');
            return hit?.dataset.nativeTranscriptJump === token && window.consoleTranscriptV1?.jumpToLatest(token);
            """, arguments: ["token": anchor.token, "x": rect.midX, "y": rect.midY],
            in: nil, in: .page, completionHandler: nil)
    }

    var needsTransparentWeb: Bool {
        placement?.file != nil || placement?.transfer != nil
    }

    func captureBackdrop(for token: String?) {
        // beforetoggle is sent before WebKit presents the form. Copy its last
        // displayed pixels once, keeping them fixed when the keyboard resizes the web view.
        openingBackdrop = nil
        guard let token, let web, web.window != nil, !web.bounds.isEmpty else { return }
        var captured = false
        let image = UIGraphicsImageRenderer(bounds: web.bounds).image { _ in
            captured = web.drawHierarchy(in: web.bounds, afterScreenUpdates: false)
        }
        if captured { openingBackdrop = (token, image) }
    }

    func update(_ next: Placement?) {
        let previous = placement?.transfer?.token
        placement = next
        let style: UIUserInterfaceStyle = next?.theme == "dark" ? .dark : next?.theme == "light" ? .light : .unspecified
        canvasColor = needsTransparentWeb && style != .unspecified
            ? UIColor.systemBackground.resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
            : nil
        for view in [file, transfer, jump] { view.overrideUserInterfaceStyle = style }
        if previous != next?.transfer?.token {
            backdrop.image = nil
            if let token = next?.transfer?.token {
                if let captured = openingBackdrop, captured.token == token {
                    backdrop.image = captured.image
                }
                web?.callAsyncJavaScript("return window.consoleGlassPrepared?.(token, available)",
                    arguments: ["token": token, "available": backdrop.image != nil],
                    in: nil, in: .defaultClient, completionHandler: nil)
            }
            transfer.isHidden = backdrop.image == nil
        }
        if next == nil { openingBackdrop = nil }
        layout()
    }

    func layout() {
        guard let web, let container = web.superview else { return }
        let inset = web.scrollView.adjustedContentInset
        func frame(_ box: Placement.Box) -> CGRect {
            web.convert(box.cgRect.offsetBy(dx: inset.left, dy: inset.top), to: container)
        }
        for (view, box) in [(file, placement?.file), (jump, jumpAnchor?.rect)] {
            view.isHidden = box == nil
            if let box { view.frame = frame(box) }
        }
        if let box = placement?.transfer?.rect {
            transfer.frame = frame(box)
            backdrop.frame = CGRect(origin: CGPoint(x: -box.x, y: -box.y), size: backdrop.image?.size ?? web.bounds.size)
        }
    }
}
