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

    static func consolePlainIcon(_ systemName: String, pointSize: CGFloat = 15, weight: UIImage.SymbolWeight = .semibold) -> Self {
        let symbol = UIImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        var config = Self.plain()
        config.baseForegroundColor = .label
        config.contentInsets = .zero
        config.image = UIImage(systemName: systemName, withConfiguration: symbol)
        return config
    }
}

extension UITextField {
    static func makeConsoleSearchField(accessibilityIdentifier: String) -> UITextField {
        let field = UITextField()
        field.accessibilityIdentifier = accessibilityIdentifier
        field.borderStyle = .none
        field.backgroundColor = .clear
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.textColor = .label
        field.autocorrectionType = .no
        field.autocapitalizationType = .none
        field.returnKeyType = .search
        field.clearButtonMode = .whileEditing

        let iconConfig = UIImage.SymbolConfiguration(pointSize: 15, weight: .medium)
        let iconView = UIImageView(image: UIImage(systemName: "magnifyingglass", withConfiguration: iconConfig))
        iconView.tintColor = .secondaryLabel
        iconView.contentMode = .center
        let leftContainer = UIView(frame: CGRect(x: 0, y: 0, width: 32, height: 36))
        iconView.frame = CGRect(x: 6, y: 0, width: 22, height: 36)
        leftContainer.addSubview(iconView)
        field.leftView = leftContainer
        field.leftViewMode = .always
        return field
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

final class ConsoleChatHeaderBackdrop: UIVisualEffectView {
    private let divider = UIView()

    var showsDivider = false {
        didSet { divider.isHidden = !showsDivider }
    }

    init() {
        if #available(iOS 26.0, *) {
            super.init(effect: UIGlassEffect(style: .regular))
            cornerConfiguration = .capsule()
        } else {
            super.init(effect: UIBlurEffect(style: .systemChromeMaterial))
            clipsToBounds = true
            layer.borderWidth = 0.5
            layer.borderColor = UIColor.separator.cgColor
        }
        isUserInteractionEnabled = false
        isHidden = true
        divider.backgroundColor = UIColor.separator.withAlphaComponent(0.45)
        divider.isHidden = true
        contentView.addSubview(divider)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func layoutSubviews() {
        super.layoutSubviews()
        if #unavailable(iOS 26.0) {
            layer.cornerRadius = bounds.height / 2
        }
        let pixel = 1 / max(traitCollection.displayScale, 1)
        let dividerHeight: CGFloat = 18
        divider.frame = CGRect(
            x: floor(bounds.midX),
            y: (bounds.height - dividerHeight) / 2,
            width: pixel,
            height: dividerHeight
        )
    }
}

final class ConsoleChatWorkspaceButton: UIButton {
    init(action: UIAction) {
        super.init(frame: .zero)
        let symbol = UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        var config = UIButton.Configuration.plain()
        config.baseForegroundColor = .label
        config.contentInsets = .zero
        config.image = UIImage(systemName: "folder", withConfiguration: symbol)
        configuration = config
        accessibilityIdentifier = "conversation.workspace"
        accessibilityLabel = String(localized: "Workspace")
        isHidden = true
        addAction(action, for: .primaryActionTriggered)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }
}

final class ConsoleChatActionsButton: UIButton {
    init() {
        super.init(frame: .zero)
        let symbol = UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
        var config = UIButton.Configuration.plain()
        config.baseForegroundColor = .label
        config.contentInsets = .zero
        config.image = UIImage(systemName: "ellipsis", withConfiguration: symbol)
        configuration = config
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
