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
        let token, file, title: String
        let close: Control
        let loading: Bool?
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

        previousButton.setImage(UIImage(systemName: "chevron.left"), for: .normal)
        previousButton.tintColor = .label
        previousButton.addAction(UIAction { [weak self] _ in
            if let id = self?.paging?.previous.id { self?.onStep?(id) }
        }, for: .primaryActionTriggered)

        pageButton.tintColor = .label
        pageButton.titleLabel?.font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        pageButton.contentEdgeInsets = UIEdgeInsets(top: 0, left: 6, bottom: 0, right: 6)
        pageButton.addAction(UIAction { [weak self] _ in
            if let page = self?.paging { self?.onJump?(page) }
        }, for: .primaryActionTriggered)

        nextButton.setImage(UIImage(systemName: "chevron.right"), for: .normal)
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

/// Single-row native header above the shared document surface. Search swaps in
/// place within the same 46pt row so opening the keyboard never shifts layout.
@MainActor final class ConsoleDocumentBar: UIView, UITextFieldDelegate {
    typealias Control = ConsoleDocument.Control
    static let barHeight: CGFloat = 46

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
    private let heading = UIStackView()
    private let separator = UIView()
    private let title = UILabel()
    private let field = UISearchTextField()
    private let count = UILabel()
    private let moreButton = UIButton(type: .system)
    private enum Mode { case reading, searching }
    private var mode = Mode.reading

    override var overrideUserInterfaceStyle: UIUserInterfaceStyle {
        didSet { pagingBar.overrideUserInterfaceStyle = overrideUserInterfaceStyle }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isHidden = true
        backgroundColor = .systemBackground
        title.font = .preferredFont(forTextStyle: .headline)
        title.adjustsFontForContentSizeCategory = true
        title.lineBreakMode = .byTruncatingMiddle
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        title.accessibilityTraits = .header
        count.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        count.textColor = .secondaryLabel
        count.adjustsFontSizeToFitWidth = true
        count.minimumScaleFactor = 0.7
        field.autocorrectionType = .no
        field.autocapitalizationType = .none
        field.returnKeyType = .search
        field.delegate = self
        field.addTarget(self, action: #selector(searchChanged), for: .editingChanged)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        moreButton.setImage(UIImage(systemName: "ellipsis.circle"), for: .normal)
        moreButton.tintColor = .label
        moreButton.showsMenuAsPrimaryAction = true
        moreButton.widthAnchor.constraint(equalToConstant: 44).isActive = true
        moreButton.heightAnchor.constraint(equalToConstant: 44).isActive = true
        heading.alignment = .center
        addSubview(heading)
        separator.backgroundColor = .separator
        addSubview(separator)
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
        let pixel = 1 / max(traitCollection.displayScale, 1)
        heading.frame = CGRect(x: 6, y: 0, width: bounds.width - 12, height: Self.barHeight)
        separator.frame = CGRect(x: 0, y: bounds.height - pixel, width: bounds.width, height: pixel)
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

    private func button(_ symbol: String?, _ label: String, tap: @escaping (ConsoleDocumentBar) -> Void) -> UIButton {
        let button = UIButton(type: .system, primaryAction: UIAction { [weak self] _ in
            if let self { tap(self) }
        })
        button.accessibilityLabel = label
        if let symbol { button.setImage(UIImage(systemName: symbol), for: .normal) }
        button.tintColor = .label
        button.isEnabled = isInteractive
        if symbol == nil {
            button.titleLabel?.font = .monospacedDigitSystemFont(ofSize: 14, weight: .medium)
            button.titleLabel?.adjustsFontSizeToFitWidth = true
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        } else {
            button.widthAnchor.constraint(equalToConstant: 44).isActive = true
        }
        button.heightAnchor.constraint(equalToConstant: 44).isActive = true
        return button
    }

    private func action(_ control: Control, _ symbol: String?, selected: Bool = false) -> UIButton {
        let item = button(symbol, control.label) { $0.queue.enqueue(control.id) }
        item.isEnabled = isInteractive && control.enabled
        if selected {
            item.tintColor = .systemBlue
            item.accessibilityTraits.insert(.selected)
        }
        return item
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
        case "browseFiles", "preview", "share", "download": .file
        default: .view
        }
    }

    private static func extraSymbol(_ id: String) -> String? {
        switch id {
        case "browseFiles": "folder"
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

    private func refresh(_ state: ConsoleDocument?) {
        let keepMore = state?.tools != nil && mode != .searching &&
            (state?.tools?.zoom != nil || state?.tools?.extra.isEmpty == false || state?.tools?.warning != nil)
        // Keep the active text field or presented menu anchor mounted across token updates.
        for view in heading.arrangedSubviews {
            if view === field && mode == .searching { continue }
            if view === moreButton && keepMore { continue }
            view.removeFromSuperview()
        }
        guard let state else {
            pagingBar.apply(nil, interactive: isInteractive)
            return
        }
        guard let doc = state.tools else {
            pagingBar.apply(nil, interactive: isInteractive)
            title.text = state.header.title
            heading.addArrangedSubview(action(state.header.close, "chevron.backward"))
            heading.addArrangedSubview(title)
            let progress = UIActivityIndicatorView(style: .medium)
            progress.startAnimating()
            let slot = UIView()
            progress.translatesAutoresizingMaskIntoConstraints = false
            slot.addSubview(progress)
            NSLayoutConstraint.activate([
                slot.widthAnchor.constraint(equalToConstant: 44),
                slot.heightAnchor.constraint(equalToConstant: 44),
                progress.centerXAnchor.constraint(equalTo: slot.centerXAnchor),
                progress.centerYAnchor.constraint(equalTo: slot.centerYAnchor)
            ])
            heading.addArrangedSubview(slot)
            return
        }

        pagingBar.apply(doc.paging, interactive: isInteractive)

        if mode == .searching, let search = doc.search {
            field.placeholder = search.label
            field.isEnabled = isInteractive
            if field.superview == nil { heading.insertArrangedSubview(field, at: 0) }
            count.text = search.count
            heading.setCustomSpacing(6, after: field)
            heading.addArrangedSubview(count)
            heading.addArrangedSubview(action(search.previous, "chevron.up"))
            heading.addArrangedSubview(action(search.next, "chevron.down"))
            heading.addArrangedSubview(button("checkmark", String(localized: "Done")) { $0.show(.reading) })
        } else {
            title.text = state.header.title
            heading.insertArrangedSubview(action(state.header.close, "chevron.backward"), at: 0)
            heading.insertArrangedSubview(title, at: 1)
            var insertIndex = 2
            if let search = doc.search {
                heading.insertArrangedSubview(
                    button("magnifyingglass", search.label) { $0.show(.searching) },
                    at: insertIndex
                )
                insertIndex += 1
            }
            if keepMore {
                moreButton.accessibilityLabel = String(localized: "More")
                moreButton.isEnabled = isInteractive
                moreButton.menu = menu(doc, token: state.header.token)
                if moreButton.superview == nil {
                    heading.addArrangedSubview(moreButton)
                }
            }
        }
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
