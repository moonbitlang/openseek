import SwiftUI

/// Keeps the live conversation visible to the right as the sidebar slides in.
@MainActor final class SidebarDrawer: UIViewController, UIGestureRecognizerDelegate {
    private let model: NavigationModel
    private let perform: (String, String?) -> Void
    private lazy var panel = UIHostingController(rootView: ConsoleNavigator(
        model: model, perform: perform, openWorkspaces: { [weak self] in self?.showWorkspaces() },
        close: { [weak self] in self?.settle(open: false) }))
    private var workspaces: UIHostingController<RemoteWorkspaces>?
    private let surface: UIView
    private weak var conversation: UIView?
    private var heldConversation: UIView?
    private let backdrop = UIButton(type: .custom)
    private var onDismiss: (() -> Void)?
    private var progress: CGFloat = 0
    private var closing = false

    init(model: NavigationModel, conversation: UIView, perform: @escaping (String, String?) -> Void,
         onDismiss: @escaping () -> Void) {
        self.model = model
        self.perform = perform
        if #available(iOS 26.0, *) {
            let effect = UIGlassEffect(style: .regular)
            effect.tintColor = UIColor.systemBackground.withAlphaComponent(0.48)
            let glass = UIVisualEffectView(effect: effect)
            glass.cornerConfiguration = .uniformCorners(radius: 24)
            surface = glass
        } else {
            surface = UIView()
            surface.backgroundColor = .systemBackground
        }
        self.conversation = conversation
        self.onDismiss = onDismiss
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        view.accessibilityViewIsModal = true
        backdrop.backgroundColor = .black
        backdrop.isAccessibilityElement = false // The panel has its own accessible close button.
        backdrop.accessibilityIdentifier = "navigation.backdrop"
        backdrop.addAction(UIAction { [weak self] _ in self?.settle(open: false) }, for: .touchUpInside)
        backdrop.frame = view.bounds
        backdrop.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(backdrop)
        addChild(panel)
        surface.accessibilityIdentifier = "navigation.surface"
        view.addSubview(surface)
        let content = (surface as? UIVisualEffectView)?.contentView ?? surface
        panel.view.backgroundColor = .clear
        panel.view.frame = content.bounds
        panel.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        content.addSubview(panel.view)
        panel.didMove(toParent: self)
        let swipe = UIPanGestureRecognizer(target: self, action: #selector(pan(_:)))
        swipe.delegate = self
        view.addGestureRecognizer(swipe)
    }

    private var width: CGFloat { view.bounds.width * 0.55 }

    func showWorkspaces() {
        guard workspaces == nil, !closing else { return }
        view.endEditing(true)
        let host = UIHostingController(rootView: RemoteWorkspaces(
            model: model, perform: perform, showSidebar: { [weak self] in self?.showSidebar() },
            close: { [weak self] in self?.settle(open: false) }))
        workspaces = host
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.view.backgroundColor = .systemBackground
        view.addSubview(host.view)
        host.didMove(toParent: self)
        surface.isHidden = true
        backdrop.isHidden = true
        UIAccessibility.post(notification: .screenChanged, argument: host.view)
    }

    private func showSidebar() {
        guard let workspaces else { return }
        workspaces.willMove(toParent: nil)
        workspaces.view.removeFromSuperview()
        workspaces.removeFromParent()
        self.workspaces = nil
        surface.isHidden = false
        backdrop.isHidden = false
        UIAccessibility.post(notification: .screenChanged, argument: panel.view)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        surface.bounds.size = CGSize(width: width, height: view.bounds.height)
        surface.center = CGPoint(x: width / 2, y: view.bounds.midY)
        apply(progress)
    }

    func track(openingDistance: CGFloat) {
        guard width > 0 else { return }
        apply(openingDistance / width)
    }

    func holdConversation() {
        guard workspaces == nil, heldConversation == nil,
              let snapshot = conversation?.snapshotView(afterScreenUpdates: false) else { return }
        snapshot.frame = view.bounds
        snapshot.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        snapshot.isUserInteractionEnabled = false
        snapshot.accessibilityElementsHidden = true
        view.insertSubview(snapshot, belowSubview: backdrop)
        heldConversation = snapshot
        apply(progress)
    }

    func releaseConversation() {
        heldConversation?.removeFromSuperview()
        heldConversation = nil
    }

    private func apply(_ value: CGFloat) {
        progress = min(1, max(0, value))
        surface.transform = CGAffineTransform(translationX: (progress - 1) * width, y: 0)
        // The glass samples the live conversation beneath the sliding drawer.
        if #unavailable(iOS 26.0) {
            conversation?.transform = CGAffineTransform(translationX: progress * width, y: 0)
            heldConversation?.transform = conversation?.transform ?? .identity
        }
        backdrop.alpha = progress * 0.24
        heldConversation?.alpha = progress
        workspaces?.view.alpha = progress
    }

    func settle(open: Bool, animated: Bool = true) {
        guard onDismiss != nil, !closing || !animated else { return }
        closing = !open
        let target: CGFloat = open ? 1 : 0
        guard animated, !UIAccessibility.isReduceMotionEnabled, view.window != nil else {
            UIView.performWithoutAnimation { apply(target) }
            didSettle(open: open)
            return
        }
        UIView.animate(withDuration: 0.25, delay: 0, options: [.beginFromCurrentState, .curveEaseOut]) {
            self.apply(target)
        } completion: { _ in self.didSettle(open: open) }
    }

    private func didSettle(open: Bool) {
        guard closing == !open, let onDismiss else { return }
        if open {
            UIAccessibility.post(notification: .screenChanged, argument: workspaces?.view ?? panel.view)
        } else {
            self.onDismiss = nil
            onDismiss()
        }
    }

    private func finishPan(velocity: CGFloat) {
        let projected = progress + velocity * 0.16 / width
        settle(open: projected >= 0.5)
    }

    func finishOpening(_ pan: UIScreenEdgePanGestureRecognizer) {
        if pan.state == .ended { finishPan(velocity: pan.velocity(in: view).x) }
        else { settle(open: false) }
    }

    @objc private func pan(_ gesture: UIPanGestureRecognizer) {
        guard !closing else { return }
        switch gesture.state {
        case .changed: apply(1 + gesture.translation(in: view).x / width)
        case .ended: finishPan(velocity: gesture.velocity(in: view).x)
        case .cancelled: settle(open: true)
        default: break
        }
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard workspaces == nil, !closing, progress == 1, let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
        let velocity = pan.velocity(in: view)
        return velocity.x < -abs(velocity.y)
    }

    override func accessibilityPerformEscape() -> Bool { settle(open: false); return true }
}
