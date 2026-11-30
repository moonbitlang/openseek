import UIKit

final class LaunchRabbitView: UIImageView {
    init() {
        super.init(image: UIImage(resource: .launchRabbit))
        contentMode = .scaleAspectFit
        tintColor = .label
        isAccessibilityElement = true
        accessibilityIdentifier = "launch.rabbit"
        accessibilityLabel = String(localized: "Opening MoonBit 365…")
        NotificationCenter.default.addObserver(self, selector: #selector(updateMotion),
            name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override var isHidden: Bool {
        didSet { updateMotion() }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        updateMotion()
    }

    @objc private func updateMotion() {
        let key = "launch.hop"
        guard window != nil, !isHidden, !UIAccessibility.isReduceMotionEnabled else {
            layer.removeAnimation(forKey: key)
            return
        }
        guard layer.animation(forKey: key) == nil else { return }
        let height = intrinsicContentSize.height
        // Squash around the feet. The top of the hop is 12% of the mark's height.
        func pose(_ width: CGFloat, _ scale: CGFloat, lift: CGFloat = 0) -> NSValue {
            let y = height * (0.48 * (1 - scale) - lift)
            let translation = CATransform3DMakeTranslation(0, y, 0)
            return NSValue(caTransform3D: CATransform3DScale(translation, width, scale, 1))
        }
        let rest = pose(1, 1)
        let hop = CAKeyframeAnimation(keyPath: "transform")
        hop.values = [rest, rest, pose(1.035, 0.955), pose(0.99, 1.013, lift: 0.12),
                      pose(1.025, 0.969), rest, rest]
        hop.keyTimes = [0, 0.22, 0.32, 0.53, 0.71, 0.83, 1]
        hop.timingFunctions = [
            CAMediaTimingFunction(name: .linear), CAMediaTimingFunction(name: .easeInEaseOut),
            CAMediaTimingFunction(controlPoints: 0.17, 0.74, 0.27, 1),
            CAMediaTimingFunction(controlPoints: 0.5, 0, 0.88, 0.44),
            CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .linear),
        ]
        hop.duration = 1.9
        hop.repeatCount = .infinity
        layer.add(hop, forKey: key)
    }
}
