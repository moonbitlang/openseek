import SwiftUI

extension UIButton.Configuration {
    static func consoleButton() -> Self {
        var config: Self
        if #available(iOS 26.0, *) {
            config = .glass()
        } else {
            config = .gray()
        }
        config.cornerStyle = .capsule
        config.baseForegroundColor = .label
        return config
    }

    static func consoleIcon(_ image: UIImage?) -> Self {
        var config = consoleButton()
        config.contentInsets = .zero
        config.image = image
        return config
    }
}

final class ConsoleMenuButton: UIButton {
    init(action: UIAction) {
        super.init(frame: .zero)
        let glyph = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 11)).image { _ in
            for bar in [CGRect(x: 0, y: 0, width: 20, height: 2), CGRect(x: 0, y: 9, width: 13, height: 2)] {
                UIBezierPath(roundedRect: bar, cornerRadius: 1).fill()
            }
        }
        configuration = .consoleIcon(glyph.withRenderingMode(.alwaysTemplate))
        accessibilityIdentifier = "navigation.open"
        accessibilityLabel = String(localized: "Navigation")
        isHidden = true
        addAction(action, for: .primaryActionTriggered)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }
}

final class ConsoleChatActionsButton: UIButton {
    init() {
        super.init(frame: .zero)
        let symbol = UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
        configuration = .consoleIcon(UIImage(systemName: "ellipsis", withConfiguration: symbol))
        accessibilityIdentifier = "conversation.actions"
        accessibilityLabel = String(localized: "Conversation actions")
        showsMenuAsPrimaryAction = true
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }
}

/// Shared control surfaces for the iPhone shell, including older iOS versions.
extension View {
    // Render adjacent controls together without joining independent actions at rest.
    @ViewBuilder func consoleGlassGroup() -> some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: 0) { self }
        } else {
            self
        }
    }

    @ViewBuilder func consoleBar(edge: VerticalEdge, @ViewBuilder content: () -> some View) -> some View {
        if #available(iOS 26.0, *) {
            safeAreaBar(edge: edge, spacing: 0) { content().consoleGlassGroup() }
        } else {
            safeAreaInset(edge: edge, spacing: 0) { content().background(.bar) }
        }
    }

    @ViewBuilder func consoleGlass(in shape: some InsettableShape, interactive: Bool = false) -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
        } else {
            background(.regularMaterial, in: shape)
        }
    }

    @ViewBuilder func consoleButton(prominent: Bool, onGlass: Bool = false) -> some View {
        if onGlass {
            buttonStyle(.plain)
        } else if #available(iOS 26.0, *) {
            if prominent { buttonStyle(.glassProminent) } else { buttonStyle(.glass) }
        } else {
            if prominent { buttonStyle(.borderedProminent) } else { buttonStyle(.bordered) }
        }
    }
}
