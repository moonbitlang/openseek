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
    struct Header: Decodable {
        let token, file, title: String
        let close: Control
        let loading: Bool?
    }
    struct Tools: Decodable {
        let version: String
        let zoomOut, zoomIn, reset, fit: Control
        let zoom: Int
        let fitWidth, pagesOpen: Bool
        let pages: Control?
        let paging: Paging?
        let search: Search?
        let extra: [Control]
        let warning: String?
    }
    let header: Header
    let tools: Tools?

    init(from decoder: Decoder) throws {
        header = try Header(from: decoder)
        tools = header.loading == true ? nil : try Tools(from: decoder)
    }
}

/// Lives above the existing document surface. Changing tools never replaces
/// the web view, including while a search field owns the software keyboard.
@MainActor final class ConsoleDocumentBar: UIView, UITextFieldDelegate {
    typealias Control = ConsoleDocument.Control
    var send: ((String, String, String?, @escaping (Bool) -> Void) -> Void)?
    var setLayout: ((CGFloat, Bool) -> Void)?
    weak var presenter: UIViewController?
    private weak var prompt: UIAlertController?
    private var document: ConsoleDocument?
    private let queue = ConsoleFormQueue()
    private let heading = UIStackView()
    private let tools = UIStackView()
    private let title = UILabel()
    private let field = UISearchTextField()
    private let count = UILabel()
    private enum Mode { case reading, searching, expanded }
    private var mode = Mode.reading
    private let rowHeight: CGFloat = 46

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
        for row in [heading, tools] {
            row.alignment = .center
            addSubview(row)
        }
        queue.submit = { [weak self] id, value, done in
            guard let self, let document, let send else { done(false); return }
            send(document.header.token, id, value, done)
        }
        queue.onEditFailure = { [weak self] in self?.field.text = self?.document?.tools?.search?.value }
    }

    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: isHidden ? 0 : rowHeight * (tools.isHidden ? 1 : 2))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        heading.frame = CGRect(x: 6, y: 0, width: bounds.width - 12, height: rowHeight)
        tools.frame = CGRect(x: 8, y: rowHeight, width: bounds.width - 16, height: rowHeight)
    }

    func apply(_ next: ConsoleDocument?) {
        let changed = next?.header.file != document?.header.file || next?.tools?.version != document?.tools?.version
        if changed {
            queue.reset()
            prompt?.dismiss(animated: false)
            field.resignFirstResponder()
            mode = next?.tools?.search?.value.isEmpty == false ? .searching : .reading
        }
        document = next
        isHidden = next == nil
        if changed { updateLayout() }
        if !queue.editing && !field.isFirstResponder { field.text = next?.tools?.search?.value }
        refresh(next)
    }

    private func updateLayout() {
        tools.isHidden = mode == .expanded || document?.tools == nil
        invalidateIntrinsicContentSize()
        setLayout?(intrinsicContentSize.height, mode == .expanded)
    }

    private func show(_ mode: Mode) {
        guard let document, document.tools != nil else { return }
        if mode == .searching, document.tools?.search == nil { return }
        if self.mode == .searching, let search = document.tools?.search {
            field.resignFirstResponder()
            field.text = ""
            queue.enqueue(search.id, value: "")
        }
        self.mode = mode
        updateLayout()
        refresh(document)
        if mode == .searching { field.becomeFirstResponder() }
    }

    private func button(_ symbol: String?, _ label: String, tap: @escaping (ConsoleDocumentBar) -> Void) -> UIButton {
        let button = UIButton(type: .system, primaryAction: UIAction { [weak self] _ in
            if let self { tap(self) }
        })
        button.accessibilityLabel = label
        if let symbol { button.setImage(UIImage(systemName: symbol), for: .normal) }
        button.tintColor = .label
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
        item.isEnabled = control.enabled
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

    private func menu(_ doc: ConsoleDocument.Tools, token: String) -> UIMenu {
        var items = doc.extra.map { control in
            UIAction(title: control.label, attributes: control.disabled ? .disabled : []) { [weak self] _ in
                guard self?.document?.header.token == token else { return }
                self?.queue.enqueue(control.id)
            }
        }
        if let warning = doc.warning {
            let label = String(localized: "Preview details")
            items.append(UIAction(title: label, image: UIImage(systemName: "info.circle")) { [weak self] _ in
                guard let self, document?.header.token == token else { return }
                let alert = UIAlertController(title: label, message: warning, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: String(localized: "Done"), style: .default))
                present(alert)
            })
        }
        items.append(UIAction(title: String(localized: "All tools"), image: UIImage(systemName: "slider.horizontal.3")) { [weak self] _ in
            guard self?.document?.header.token == token else { return }
            self?.show(.expanded)
        })
        return UIMenu(children: items)
    }

    private func refresh(_ state: ConsoleDocument?) {
        // Keep the same text field in the responder chain during token rotation.
        for row in [heading, tools] {
            for view in row.arrangedSubviews where view !== field || mode != .searching {
                view.removeFromSuperview()
            }
        }
        guard let state else { return }
        title.text = state.header.title
        heading.addArrangedSubview(action(state.header.close, "chevron.backward"))
        heading.addArrangedSubview(title)
        guard let doc = state.tools else {
            let progress = UIActivityIndicatorView(style: .medium)
            progress.startAnimating()
            heading.addArrangedSubview(progress)
            return
        }
        if mode != .reading {
            heading.addArrangedSubview(button("checkmark", String(localized: "Done")) { $0.show(.reading) })
        } else {
            if let pages = doc.pages, doc.paging != nil {
                heading.addArrangedSubview(action(pages, "sidebar.left", selected: doc.pagesOpen))
            }
            if let search = doc.search {
                heading.addArrangedSubview(button("magnifyingglass", search.label) { $0.show(.searching) })
            }
            let more = button("ellipsis.circle", String(localized: "More")) { _ in }
            more.menu = menu(doc, token: state.header.token)
            more.showsMenuAsPrimaryAction = true
            heading.addArrangedSubview(more)
        }
        if mode == .searching, let search = doc.search {
            field.placeholder = search.label
            if field.superview == nil { tools.addArrangedSubview(field) }
            count.text = search.count
            tools.setCustomSpacing(8, after: field)
            tools.addArrangedSubview(count)
            tools.addArrangedSubview(action(search.previous, "chevron.up"))
            tools.addArrangedSubview(action(search.next, "chevron.down"))
        } else if mode == .reading {
            if let page = doc.paging {
                tools.addArrangedSubview(action(page.previous, "chevron.left"))
                let jump = button(nil, page.label) { $0.jump(page) }
                jump.setTitle("\(page.current) / \(page.total)", for: .normal)
                jump.accessibilityValue = jump.currentTitle
                tools.addArrangedSubview(jump)
                tools.addArrangedSubview(action(page.next, "chevron.right"))
            } else if let pages = doc.pages {
                tools.addArrangedSubview(action(pages, "sidebar.left", selected: doc.pagesOpen))
            }
            tools.addArrangedSubview(UIView())
            tools.addArrangedSubview(action(doc.zoomOut, "minus"))
            let reset = action(doc.reset, nil)
            reset.setTitle("\(doc.zoom)%", for: .normal)
            reset.accessibilityValue = reset.currentTitle
            tools.addArrangedSubview(reset)
            tools.addArrangedSubview(action(doc.zoomIn, "plus"))
            tools.addArrangedSubview(action(doc.fit, "arrow.left.and.right", selected: doc.fitWidth))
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
