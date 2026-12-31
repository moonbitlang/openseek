import UIKit

struct ConsoleDocument: Decodable {
    typealias Control = ConsoleSettings.Control
    struct Paging: Decodable {
        let id, label: String
        let current, total: Int
        let previous, next: Control
    }
    struct Search: Decodable {
        let id, label, value, count: String
        let previous, next: Control
    }
    struct Zoom: Decodable {
        let zoomOut, zoomIn, reset, fit: Control
        let zoom: Int
        let fitWidth: Bool
    }
    struct Header: Decodable {
        private enum CodingKeys: String, CodingKey {
            case token, file, title, close, loading, launcher
        }
        let token, file, title: String
        let close: Control
        let loading: Bool?
        let launcher: [Control]

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            token = try container.decode(String.self, forKey: .token)
            file = try container.decode(String.self, forKey: .file)
            title = try container.decode(String.self, forKey: .title)
            close = try container.decode(Control.self, forKey: .close)
            loading = try container.decodeIfPresent(Bool.self, forKey: .loading)
            launcher = try container.decodeIfPresent([Control].self, forKey: .launcher) ?? []
        }
    }
    struct Tools: Decodable {
        private enum CodingKeys: String, CodingKey {
            case version, zoomOut, paging, search, extra, warning
        }
        let version: String
        let zoom: Zoom?
        let paging: Paging?
        let search: Search?
        let extra: [Control]
        let warning: String?

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            version = try container.decode(String.self, forKey: .version)
            paging = try container.decodeIfPresent(Paging.self, forKey: .paging)
            search = try container.decodeIfPresent(Search.self, forKey: .search)
            extra = try container.decode([Control].self, forKey: .extra)
            warning = try container.decodeIfPresent(String.self, forKey: .warning)
            if container.contains(.zoomOut), !(try container.decodeNil(forKey: .zoomOut)) {
                zoom = try Zoom(from: decoder)
            } else {
                zoom = nil
            }
        }
    }
    let header: Header
    let tools: Tools?

    init(from decoder: Decoder) throws {
        header = try Header(from: decoder)
        tools = header.loading == true ? nil : try Tools(from: decoder)
    }
}

/// Compact floating bottom capsule for multi-page documents and multi-hunk diffs.
@MainActor final class ConsoleDocumentPagingBar: UIView {
    static let pillHeight: CGFloat = 44

    var onStep: ((String) -> Void)?
    var onJump: ((ConsoleDocument.Paging) -> Void)?
    private var paging: ConsoleDocument.Paging?
    private var isInteractive = true
    private let backdrop: UIVisualEffectView
    private let stack = UIStackView()
    private let previousButton = UIButton(type: .system)
    private let pageButton = UIButton(type: .system)
    private let nextButton = UIButton(type: .system)

    override init(frame: CGRect) {
        if #available(iOS 26.0, *) {
            let view = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
            view.cornerConfiguration = .capsule()
            backdrop = view
        } else {
            let view = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
            view.layer.cornerRadius = Self.pillHeight / 2
            view.clipsToBounds = true
            view.layer.borderWidth = 0.5
            view.layer.borderColor = UIColor.separator.cgColor
            backdrop = view
        }
        super.init(frame: frame)
        isHidden = true
        backdrop.translatesAutoresizingMaskIntoConstraints = false
        addSubview(backdrop)
        stack.alignment = .center
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        backdrop.contentView.addSubview(stack)

        let chevronConfig = UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
        previousButton.setImage(UIImage(systemName: "chevron.left", withConfiguration: chevronConfig), for: .normal)
        previousButton.tintColor = .label
        previousButton.addAction(UIAction { [weak self] _ in
            if let id = self?.paging?.previous.id { self?.onStep?(id) }
        }, for: .primaryActionTriggered)

        pageButton.tintColor = .label
        pageButton.titleLabel?.font = .monospacedDigitSystemFont(ofSize: 14, weight: .semibold)
        pageButton.contentEdgeInsets = UIEdgeInsets(top: 0, left: 8, bottom: 0, right: 8)
        pageButton.addAction(UIAction { [weak self] _ in
            if let page = self?.paging { self?.onJump?(page) }
        }, for: .primaryActionTriggered)

        nextButton.setImage(UIImage(systemName: "chevron.right", withConfiguration: chevronConfig), for: .normal)
        nextButton.tintColor = .label
        nextButton.addAction(UIAction { [weak self] _ in
            if let id = self?.paging?.next.id { self?.onStep?(id) }
        }, for: .primaryActionTriggered)

        for button in [previousButton, pageButton, nextButton] {
            stack.addArrangedSubview(button)
        }
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Self.pillHeight),
            backdrop.topAnchor.constraint(equalTo: topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: bottomAnchor),
            backdrop.leadingAnchor.constraint(equalTo: leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: backdrop.contentView.topAnchor),
            stack.bottomAnchor.constraint(equalTo: backdrop.contentView.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: backdrop.contentView.leadingAnchor, constant: 4),
            stack.trailingAnchor.constraint(equalTo: backdrop.contentView.trailingAnchor, constant: -4),
            previousButton.widthAnchor.constraint(equalToConstant: 44),
            previousButton.heightAnchor.constraint(equalToConstant: Self.pillHeight),
            pageButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 56),
            pageButton.heightAnchor.constraint(equalToConstant: Self.pillHeight),
            nextButton.widthAnchor.constraint(equalToConstant: 44),
            nextButton.heightAnchor.constraint(equalToConstant: Self.pillHeight)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func apply(_ next: ConsoleDocument.Paging?, interactive: Bool) {
        paging = next
        isInteractive = interactive
        isHidden = next == nil
        guard let next else { return }
        previousButton.accessibilityLabel = next.previous.label
        previousButton.isEnabled = interactive && next.previous.enabled
        pageButton.accessibilityLabel = next.label
        pageButton.setTitle("\(next.current) / \(next.total)", for: .normal)
        pageButton.accessibilityValue = pageButton.currentTitle
        pageButton.isEnabled = interactive
        nextButton.accessibilityLabel = next.next.label
        nextButton.isEnabled = interactive && next.next.enabled
    }
}

/// Single-row 56pt native Liquid Glass header above the shared document surface.
/// Search swaps in place within the same 56pt row so opening the keyboard never shifts layout.
@MainActor final class ConsoleDocumentBar: UIView, UITextFieldDelegate {
    typealias Control = ConsoleDocument.Control
    static let barHeight: CGFloat = 56
    private static let horizontalInset: CGFloat = 16
    private static let controlHeight: CGFloat = 44

    var send: ((String, String, String?, @escaping (Bool) -> Void) -> Void)?
    var setLayout: ((CGFloat) -> Void)?
    var isInteractive = true {
        didSet {
            if isInteractive != oldValue {
                refresh(document)
            }
        }
    }
    weak var presenter: UIViewController?
    let pagingBar = ConsoleDocumentPagingBar()
    private weak var prompt: UIAlertController?
    private var document: ConsoleDocument?
    private let queue = ConsoleFormQueue()
    private let closeButton = UIButton(type: .system)
    private let switcherButton = ConsoleWorkspaceBar.makeSectionSwitcherButton(accessibilityIdentifier: "document.switcher")
    private let title = UILabel()
    private let trailingBackdrop = ConsoleChatHeaderBackdrop()
    private let searchButton = UIButton(type: .system)
    private let moreButton = UIButton(type: .system)
    private let loadingIndicator = UIActivityIndicatorView(style: .medium)
    private let searchBackdrop = ConsoleChatHeaderBackdrop()
    private let field = UITextField.makeConsoleSearchField(accessibilityIdentifier: "document.searchField")
    private let count = UILabel()
    private let stepBackdrop = ConsoleChatHeaderBackdrop()
    private let previousMatchButton = UIButton(type: .system)
    private let nextMatchButton = UIButton(type: .system)
    private let doneSearchButton = UIButton(type: .system)
    private enum Mode { case reading, searching }
    private var mode = Mode.reading

    override var overrideUserInterfaceStyle: UIUserInterfaceStyle {
        didSet { pagingBar.overrideUserInterfaceStyle = overrideUserInterfaceStyle }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isHidden = true
        if #available(iOS 26.0, *) {
            backgroundColor = .clear
        } else {
            backgroundColor = .systemBackground
        }

        let backSymbol = UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        closeButton.configuration = .consoleIcon(UIImage(systemName: "chevron.backward", withConfiguration: backSymbol))
        closeButton.accessibilityIdentifier = "document.close"
        closeButton.addAction(UIAction { [weak self] _ in
            guard let self, let id = self.document?.header.close.id else { return }
            self.queue.enqueue(id)
        }, for: .primaryActionTriggered)

        title.font = .preferredFont(forTextStyle: .headline)
        title.adjustsFontForContentSizeCategory = true
        title.textColor = .label
        title.textAlignment = .center
        title.lineBreakMode = .byTruncatingMiddle
        title.accessibilityTraits = .header

        searchButton.configuration = .consolePlainIcon("magnifyingglass", pointSize: 15, weight: .medium)
        searchButton.accessibilityIdentifier = "document.search"
        searchButton.addAction(UIAction { [weak self] _ in
            self?.show(.searching)
        }, for: .primaryActionTriggered)

        moreButton.configuration = .consolePlainIcon("ellipsis", pointSize: 16, weight: .semibold)
        moreButton.accessibilityIdentifier = "document.more"
        moreButton.showsMenuAsPrimaryAction = true

        loadingIndicator.hidesWhenStopped = true

        field.delegate = self
        field.addTarget(self, action: #selector(searchChanged), for: .editingChanged)

        count.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        count.textColor = .secondaryLabel
        count.textAlignment = .right
        count.adjustsFontSizeToFitWidth = true
        count.minimumScaleFactor = 0.75

        stepBackdrop.showsDivider = true
        previousMatchButton.configuration = .consolePlainIcon("chevron.up", pointSize: 15, weight: .semibold)
        previousMatchButton.accessibilityIdentifier = "document.searchPrevious"
        previousMatchButton.addAction(UIAction { [weak self] _ in
            guard let self, let id = self.document?.tools?.search?.previous.id else { return }
            self.queue.enqueue(id)
        }, for: .primaryActionTriggered)

        nextMatchButton.configuration = .consolePlainIcon("chevron.down", pointSize: 15, weight: .semibold)
        nextMatchButton.accessibilityIdentifier = "document.searchNext"
        nextMatchButton.addAction(UIAction { [weak self] _ in
            guard let self, let id = self.document?.tools?.search?.next.id else { return }
            self.queue.enqueue(id)
        }, for: .primaryActionTriggered)

        let doneSymbol = UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        doneSearchButton.configuration = .consoleIcon(UIImage(systemName: "checkmark", withConfiguration: doneSymbol))
        doneSearchButton.accessibilityIdentifier = "document.searchDone"
        doneSearchButton.accessibilityLabel = String(localized: "Done")
        doneSearchButton.addAction(UIAction { [weak self] _ in
            self?.show(.reading)
        }, for: .primaryActionTriggered)

        for view in [
            closeButton, switcherButton, title, trailingBackdrop, searchButton, moreButton, loadingIndicator,
            searchBackdrop, field, count, stepBackdrop, previousMatchButton, nextMatchButton, doneSearchButton
        ] {
            addSubview(view)
        }

        pagingBar.onStep = { [weak self] id in self?.queue.enqueue(id) }
        pagingBar.onJump = { [weak self] page in self?.jump(page) }
        queue.submit = { [weak self] id, value, done in
            guard let self, let document, let send else { done(false); return }
            send(document.header.token, id, value, done)
        }
        queue.onEditFailure = { [weak self] in self?.field.text = self?.document?.tools?.search?.value }
    }

    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: isHidden ? 0 : Self.barHeight)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let inset = Self.horizontalInset
        let size = Self.controlHeight
        let topY = (Self.barHeight - size) / 2
        let width = bounds.width
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
        func mirror(_ rect: CGRect) -> CGRect {
            rtl ? CGRect(x: width - rect.maxX, y: rect.minY, width: rect.width, height: rect.height) : rect
        }

        if mode == .searching, document?.tools?.search != nil {
            let doneX = max(inset, width - inset - size)
            doneSearchButton.frame = mirror(CGRect(x: doneX, y: topY, width: size, height: size))

            let slotWidth = size
            let stepWidth = slotWidth * 2
            let stepX = max(inset, doneX - 8 - stepWidth)
            stepBackdrop.frame = mirror(CGRect(x: stepX, y: topY, width: stepWidth, height: size))
            previousMatchButton.frame = mirror(CGRect(x: stepX, y: topY, width: slotWidth, height: size))
            nextMatchButton.frame = mirror(CGRect(x: stepX + slotWidth, y: topY, width: slotWidth, height: size))

            let searchWidth = max(0, stepX - 8 - inset)
            searchBackdrop.frame = mirror(CGRect(x: inset, y: topY, width: searchWidth, height: size))
            let countText = count.text ?? ""
            let countWidth: CGFloat = countText.isEmpty ? 0 : min(52, ceil(count.sizeThatFits(CGSize(width: 80, height: size)).width) + 4)
            count.frame = mirror(CGRect(
                x: inset + max(0, searchWidth - 12 - countWidth),
                y: topY,
                width: countWidth,
                height: size
            ))
            let fieldTrailing = countWidth > 0 ? countWidth + 14 : 6
            field.frame = mirror(CGRect(
                x: inset + 6,
                y: topY + (size - 36) / 2,
                width: max(0, searchWidth - 6 - fieldTrailing),
                height: 36
            ))
            return
        }

        let closeLogical = CGRect(x: inset, y: topY, width: size, height: size)
        closeButton.frame = mirror(closeLogical)
        var trailingMinX = width - inset

        if !loadingIndicator.isHidden {
            let slotX = max(closeLogical.maxX + 8, width - inset - size)
            loadingIndicator.frame = mirror(CGRect(x: slotX, y: topY, width: size, height: size))
            trailingMinX = slotX
        } else if !searchButton.isHidden && !moreButton.isHidden {
            let slotWidth = size
            let capsuleWidth = slotWidth * 2
            let capsuleX = max(closeLogical.maxX + 8, width - inset - capsuleWidth)
            trailingBackdrop.frame = mirror(CGRect(x: capsuleX, y: topY, width: capsuleWidth, height: size))
            searchButton.frame = mirror(CGRect(x: capsuleX, y: topY, width: slotWidth, height: size))
            moreButton.frame = mirror(CGRect(x: capsuleX + slotWidth, y: topY, width: slotWidth, height: size))
            trailingMinX = capsuleX
        } else if !searchButton.isHidden {
            let buttonX = max(closeLogical.maxX + 8, width - inset - size)
            trailingBackdrop.frame = mirror(CGRect(x: buttonX, y: topY, width: size, height: size))
            searchButton.frame = mirror(CGRect(x: buttonX, y: topY, width: size, height: size))
            trailingMinX = buttonX
        } else if !moreButton.isHidden {
            let buttonX = max(closeLogical.maxX + 8, width - inset - size)
            trailingBackdrop.frame = mirror(CGRect(x: buttonX, y: topY, width: size, height: size))
            moreButton.frame = mirror(CGRect(x: buttonX, y: topY, width: size, height: size))
            trailingMinX = buttonX
        }

        let minTitleX = closeLogical.maxX + 10
        let maxTitleX = max(minTitleX, trailingMinX - 10)
        let availableWidth = max(0, maxTitleX - minTitleX)
        if !switcherButton.isHidden {
            let naturalWidth = ceil(switcherButton.sizeThatFits(CGSize(width: availableWidth, height: size)).width)
            let clampedWidth = min(naturalWidth, availableWidth)
            let idealX = floor((width - clampedWidth) / 2)
            let finalX = min(max(idealX, minTitleX), max(minTitleX, maxTitleX - clampedWidth))
            switcherButton.frame = mirror(CGRect(x: finalX, y: topY, width: clampedWidth, height: size))
        } else {
            let naturalWidth = ceil(title.sizeThatFits(CGSize(width: CGFloat.greatestFiniteMagnitude, height: Self.barHeight)).width)
            let clampedWidth = min(naturalWidth, availableWidth)
            let idealX = floor((width - clampedWidth) / 2)
            let finalX = min(max(idealX, minTitleX), max(minTitleX, maxTitleX - clampedWidth))
            title.frame = mirror(CGRect(x: finalX, y: 0, width: clampedWidth, height: Self.barHeight))
        }
    }

    func apply(_ next: ConsoleDocument?) {
        let wasHidden = isHidden
        let changed = next?.header.file != document?.header.file || next?.tools?.version != document?.tools?.version
        if changed {
            queue.reset()
            prompt?.dismiss(animated: false)
            field.resignFirstResponder()
            mode = next?.tools?.search?.value.isEmpty == false ? .searching : .reading
        } else if mode == .searching, next?.tools?.search == nil {
            field.resignFirstResponder()
            mode = .reading
        }
        document = next
        isHidden = next == nil
        if changed || isHidden != wasHidden { updateLayout() }
        if !queue.editing && !field.isFirstResponder { field.text = next?.tools?.search?.value }
        refresh(next)
    }

    private func updateLayout() {
        invalidateIntrinsicContentSize()
        setLayout?(intrinsicContentSize.height)
    }

    private func show(_ nextMode: Mode) {
        guard let document, document.tools != nil else { return }
        if nextMode == .searching, document.tools?.search == nil { return }
        if mode == .searching, nextMode != .searching, let search = document.tools?.search {
            field.resignFirstResponder()
            if !(field.text ?? "").isEmpty || !search.value.isEmpty {
                field.text = ""
                queue.enqueue(search.id, value: "")
            }
        }
        mode = nextMode
        refresh(document)
        if nextMode == .searching { field.becomeFirstResponder() }
    }

    private func jump(_ page: ConsoleDocument.Paging) {
        let alert = UIAlertController(title: page.label, message: nil, preferredStyle: .alert)
        alert.addTextField { input in
            input.keyboardType = .numberPad
            input.placeholder = "1 – \(page.total)"
        }
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: String(localized: "Done"), style: .default) { [weak self, weak alert] _ in
            guard let value = alert?.textFields?.first?.text, !value.isEmpty else { return }
            self?.queue.enqueue(page.id, value: value)
        })
        present(alert)
    }

    private func present(_ alert: UIAlertController) {
        alert.overrideUserInterfaceStyle = overrideUserInterfaceStyle
        prompt = alert
        presenter?.present(alert, animated: true)
    }

    private enum ExtraGroup { case view, semantic, review, file }

    private static func extraGroup(_ id: String) -> ExtraGroup {
        switch id {
        case "modeLine", "modeToken", "modeTree", "ignoreComments", "ignoreTests": .semantic
        case "githubComments", "githubRefresh", "markHunk", "markFile": .review
        case "preview", "share", "download": .file
        default: .view
        }
    }

    private static func extraSymbol(_ id: String) -> String? {
        switch id {
        case "share": "square.and.arrow.up"
        case "download": "arrow.down.circle"
        case "preview": "safari"
        case "viewMode": "eye"
        case "viewFile": "doc.text"
        case "viewDiff": "arrow.left.arrow.right"
        case "diffLayout": "rectangle.split.2x1"
        case "modeLine": "text.alignleft"
        case "modeToken": "sparkles"
        case "modeTree": "list.bullet.indent"
        case "ignoreComments": "text.bubble"
        case "ignoreTests": "flask"
        case "githubComments": "bubble.left.and.bubble.right"
        case "githubRefresh": "arrow.clockwise"
        case "markHunk": "checkmark.circle"
        case "markFile": "checkmark.seal"
        case "rotate": "rotate.right"
        case "fonts": "textformat"
        default: nil
        }
    }

    private static func fitSymbol(_ control: Control) -> String {
        if control.label.localizedCaseInsensitiveContains("wrap") || control.label.contains("换行") {
            return "arrow.turn.down.left"
        }
        return "arrow.left.and.right"
    }

    private static func zoomBadgeImage(_ text: String) -> UIImage {
        let font = UIFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: UIColor.black
        ]
        let textSize = (text as NSString).size(withAttributes: attributes)
        let canvas = CGSize(width: ceil(textSize.width) + 4, height: max(ceil(textSize.height), 20))
        let format = UIGraphicsImageRendererFormat.default()
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: canvas, format: format).image { _ in
            let origin = CGPoint(
                x: (canvas.width - textSize.width) / 2,
                y: (canvas.height - textSize.height) / 2
            )
            (text as NSString).draw(at: origin, withAttributes: attributes)
        }
        return image.withRenderingMode(.alwaysTemplate)
    }

    private func menu(_ doc: ConsoleDocument.Tools, token: String) -> UIMenu {
        var sections: [UIMenuElement] = []
        func extraItem(_ control: Control) -> UIAction {
            UIAction(
                title: control.label,
                image: Self.extraSymbol(control.id).flatMap { UIImage(systemName: $0) },
                attributes: control.disabled ? .disabled : [],
                state: control.isSelected ? .on : .off
            ) { [weak self] _ in
                guard self?.document?.header.token == token else { return }
                self?.queue.enqueue(control.id)
            }
        }
        let viewExtras = doc.extra.filter { Self.extraGroup($0.id) == .view }
        let semanticExtras = doc.extra.filter { Self.extraGroup($0.id) == .semantic }
        let reviewExtras = doc.extra.filter { Self.extraGroup($0.id) == .review }
        let fileExtras = doc.extra.filter { Self.extraGroup($0.id) == .file }
        var viewItems: [UIMenuElement] = []
        if let zoom = doc.zoom {
            func zoomItem(_ control: Control, image: UIImage?, titleOverride: String? = nil) -> UIAction {
                var attrs: UIMenuElement.Attributes = [.keepsMenuPresented]
                if control.disabled { attrs.insert(.disabled) }
                return UIAction(
                    title: titleOverride ?? control.label,
                    image: image,
                    attributes: attrs
                ) { [weak self] _ in
                    guard self?.document?.header.token == token else { return }
                    self?.queue.enqueue(control.id)
                }
            }
            let zoomLabel = "\(zoom.zoom)%"
            sections.append(UIMenu(
                title: "",
                options: [.displayInline, .displayAsPalette],
                children: [
                    zoomItem(zoom.zoomOut, image: UIImage(systemName: "minus")),
                    zoomItem(zoom.reset, image: Self.zoomBadgeImage(zoomLabel), titleOverride: zoomLabel),
                    zoomItem(zoom.zoomIn, image: UIImage(systemName: "plus"))
                ]
            ))
            viewItems.append(UIAction(
                title: zoom.fit.label,
                image: UIImage(systemName: Self.fitSymbol(zoom.fit)),
                attributes: zoom.fit.disabled ? .disabled : [],
                state: zoom.fitWidth ? .on : .off
            ) { [weak self] _ in
                guard self?.document?.header.token == token else { return }
                self?.queue.enqueue(zoom.fit.id)
            })
        }
        viewItems.append(contentsOf: viewExtras.map(extraItem))
        if !viewItems.isEmpty {
            sections.append(UIMenu(options: .displayInline, children: viewItems))
        }
        for group in [semanticExtras, reviewExtras, fileExtras] where !group.isEmpty {
            sections.append(UIMenu(options: .displayInline, children: group.map(extraItem)))
        }
        if let warning = doc.warning {
            let label = String(localized: "Preview details")
            let details = UIAction(title: label, image: UIImage(systemName: "info.circle")) { [weak self] _ in
                guard let self, document?.header.token == token else { return }
                let alert = UIAlertController(title: label, message: warning, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: String(localized: "Done"), style: .default))
                present(alert)
            }
            sections.append(UIMenu(options: .displayInline, children: [details]))
        }
        return UIMenu(children: sections)
    }

    private func applyCenteredHeader(_ header: ConsoleDocument.Header) {
        let sections = header.launcher.filter { $0.id != "search" }
        title.text = header.title
        if sections.isEmpty {
            switcherButton.isHidden = true
            switcherButton.menu = nil
            title.isHidden = false
            return
        }
        title.isHidden = true
        switcherButton.isHidden = false
        switcherButton.isEnabled = isInteractive
        switcherButton.accessibilityLabel = header.title
        if var config = switcherButton.configuration {
            var attributed = AttributedString(header.title)
            attributed.font = .preferredFont(forTextStyle: .headline)
            config.attributedTitle = attributed
            switcherButton.configuration = config
        }
        let token = header.token
        switcherButton.menu = ConsoleWorkspaceBar.sectionMenu(sections: sections, activeSection: nil) { [weak self] id in
            guard self?.document?.header.token == token else { return }
            self?.queue.enqueue(id)
        }
    }

    private func refresh(_ state: ConsoleDocument?) {
        guard let state else {
            pagingBar.apply(nil, interactive: isInteractive)
            loadingIndicator.stopAnimating()
            switcherButton.menu = nil
            switcherButton.isHidden = true
            trailingBackdrop.isHidden = true
            searchBackdrop.isHidden = true
            field.isHidden = true
            count.isHidden = true
            stepBackdrop.isHidden = true
            previousMatchButton.isHidden = true
            nextMatchButton.isHidden = true
            doneSearchButton.isHidden = true
            return
        }

        closeButton.accessibilityLabel = state.header.close.label
        closeButton.isEnabled = isInteractive && state.header.close.enabled

        guard let doc = state.tools else {
            pagingBar.apply(nil, interactive: isInteractive)
            closeButton.isHidden = false
            applyCenteredHeader(state.header)
            trailingBackdrop.isHidden = true
            searchButton.isHidden = true
            moreButton.isHidden = true
            moreButton.menu = nil
            searchBackdrop.isHidden = true
            field.isHidden = true
            count.isHidden = true
            stepBackdrop.isHidden = true
            previousMatchButton.isHidden = true
            nextMatchButton.isHidden = true
            doneSearchButton.isHidden = true
            loadingIndicator.startAnimating()
            setNeedsLayout()
            return
        }

        loadingIndicator.stopAnimating()
        pagingBar.apply(doc.paging, interactive: isInteractive)

        if mode == .searching, let search = doc.search {
            closeButton.isHidden = true
            switcherButton.isHidden = true
            title.isHidden = true
            trailingBackdrop.isHidden = true
            searchButton.isHidden = true
            moreButton.isHidden = true

            searchBackdrop.isHidden = false
            field.isHidden = false
            field.placeholder = search.label
            field.accessibilityLabel = search.label
            field.isEnabled = isInteractive

            count.text = search.count
            count.isHidden = search.count.isEmpty

            stepBackdrop.isHidden = false
            previousMatchButton.isHidden = false
            previousMatchButton.accessibilityLabel = search.previous.label
            previousMatchButton.isEnabled = isInteractive && search.previous.enabled

            nextMatchButton.isHidden = false
            nextMatchButton.accessibilityLabel = search.next.label
            nextMatchButton.isEnabled = isInteractive && search.next.enabled

            doneSearchButton.isHidden = false
            doneSearchButton.isEnabled = isInteractive
            setNeedsLayout()
            return
        }

        searchBackdrop.isHidden = true
        field.isHidden = true
        count.isHidden = true
        stepBackdrop.isHidden = true
        previousMatchButton.isHidden = true
        nextMatchButton.isHidden = true
        doneSearchButton.isHidden = true

        closeButton.isHidden = false
        applyCenteredHeader(state.header)

        let hasSearch = doc.search != nil
        let hasMore = doc.zoom != nil || !doc.extra.isEmpty || doc.warning != nil

        if let search = doc.search {
            searchButton.isHidden = false
            searchButton.accessibilityLabel = search.label
            searchButton.isEnabled = isInteractive
        } else {
            searchButton.isHidden = true
        }

        if hasMore {
            moreButton.isHidden = false
            moreButton.accessibilityLabel = String(localized: "More")
            moreButton.isEnabled = isInteractive
            moreButton.menu = menu(doc, token: state.header.token)
        } else {
            moreButton.isHidden = true
            moreButton.menu = nil
        }

        trailingBackdrop.isHidden = !hasSearch && !hasMore
        trailingBackdrop.showsDivider = hasSearch && hasMore
        setNeedsLayout()
    }

    @objc private func searchChanged() {
        guard let search = document?.tools?.search, field.markedTextRange == nil else { return }
        queue.enqueue(search.id, value: field.text ?? "")
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        field.resignFirstResponder()
        if let next = document?.tools?.search?.next, next.enabled { queue.enqueue(next.id) }
        return true
    }
}
