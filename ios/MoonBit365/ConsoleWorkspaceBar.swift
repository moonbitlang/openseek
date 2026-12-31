import SwiftUI
import UIKit

struct ConsoleWorkspacePanel: Decodable {
    typealias Control = ConsoleSettings.Control
    struct Search: Decodable, Equatable {
        let id, placeholder, value: String
        let submit: Control
    }
    struct Confirmation: Decodable, Equatable {
        let title, message: String
        let actions: [Control]
    }

    private enum CodingKeys: String, CodingKey {
        case token, title, section, badge, close, launcher, search, content, confirmation
    }

    let token, title: String
    let section: String?
    let badge: String?
    let close: Control
    let launcher: [Control]
    let search: Search?
    let contentPage: ConsoleToolPage?
    let confirmation: Confirmation?

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedToken = try container.decode(String.self, forKey: .token)
        token = decodedToken
        title = try container.decode(String.self, forKey: .title)
        section = try container.decodeIfPresent(String.self, forKey: .section)
        let rawBadge = try container.decodeIfPresent(String.self, forKey: .badge)
        badge = rawBadge?.isEmpty == true ? nil : rawBadge
        close = try container.decode(Control.self, forKey: .close)
        launcher = try container.decode([Control].self, forKey: .launcher)
        search = try container.decodeIfPresent(Search.self, forKey: .search)
        let items = try container.decode([ConsoleToolPage.Item].self, forKey: .content)
        contentPage = items.isEmpty ? nil : ConsoleToolPage(token: decodedToken, items: items)
        confirmation = try container.decodeIfPresent(Confirmation.self, forKey: .confirmation)
    }

    var activeSection: String {
        section ?? launcher.first(where: \.isSelected)?.id ?? "files"
    }

    static func rendersNativeBody(for page: String?) -> Bool {
        switch page {
        case "github", "jobs", "workflows": true
        default: false
        }
    }
}

/// Single-row 46pt native workspace header matching `ConsoleDocumentBar`.
@MainActor final class ConsoleWorkspaceBar: UIView, UITextFieldDelegate {
    typealias Control = ConsoleWorkspacePanel.Control
    static let barHeight: CGFloat = ConsoleDocumentBar.barHeight

    var send: ((String, String, String?, @escaping (Bool) -> Void) -> Void)?
    var onVisibilityChanged: (() -> Void)?
    var isInteractive = true {
        didSet {
            if isInteractive != oldValue {
                refresh()
            }
        }
    }

    private var panel: ConsoleWorkspacePanel?
    private var suppressedByDocumentBar = false
    private let queue = ConsoleFormQueue()
    private let backButton = UIButton(type: .system)
    private let switcherButton = UIButton(type: .system)
    private let titleLabel = UILabel()
    private let searchButton = UIButton(type: .system)
    private let searchField = UISearchTextField()
    private let separator = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isHidden = true
        backgroundColor = .systemBackground

        backButton.setImage(UIImage(systemName: "chevron.backward"), for: .normal)
        backButton.tintColor = .label
        backButton.accessibilityIdentifier = "workspace.close"
        backButton.translatesAutoresizingMaskIntoConstraints = false
        backButton.addAction(UIAction { [weak self] _ in
            guard let self, let id = self.panel?.close.id else { return }
            self.searchField.resignFirstResponder()
            self.queue.enqueue(id)
        }, for: .primaryActionTriggered)

        var switcherConfig = UIButton.Configuration.plain()
        switcherConfig.baseForegroundColor = .label
        switcherConfig.imagePlacement = .trailing
        switcherConfig.imagePadding = 5
        switcherConfig.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 10, bottom: 6, trailing: 10)
        switcherConfig.image = UIImage(
            systemName: "chevron.down",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        )
        switcherButton.configuration = switcherConfig
        switcherButton.showsMenuAsPrimaryAction = true
        switcherButton.accessibilityIdentifier = "workspace.switcher"
        switcherButton.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = .preferredFont(forTextStyle: .headline)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .label
        titleLabel.textAlignment = .center
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.accessibilityTraits = .header
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        searchButton.setImage(UIImage(systemName: "magnifyingglass"), for: .normal)
        searchButton.tintColor = .label
        searchButton.accessibilityIdentifier = "workspace.search"
        searchButton.translatesAutoresizingMaskIntoConstraints = false
        searchButton.addAction(UIAction { [weak self] _ in
            guard let self, let search = self.panel?.launcher.first(where: { $0.id == "search" }) else { return }
            self.queue.enqueue(search.id)
        }, for: .primaryActionTriggered)

        searchField.accessibilityIdentifier = "workspace.searchField"
        searchField.autocorrectionType = .no
        searchField.autocapitalizationType = .none
        searchField.returnKeyType = .search
        searchField.clearButtonMode = .whileEditing
        searchField.delegate = self
        searchField.addTarget(self, action: #selector(searchChanged), for: .editingChanged)
        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.isHidden = true

        separator.backgroundColor = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false

        for subview in [backButton, switcherButton, titleLabel, searchButton, searchField, separator] {
            addSubview(subview)
        }

        let pixel = 1 / max(UIScreen.main.scale, 1)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Self.barHeight),
            backButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            backButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            backButton.widthAnchor.constraint(equalToConstant: 44),
            backButton.heightAnchor.constraint(equalToConstant: 44),

            searchButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            searchButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            searchButton.widthAnchor.constraint(equalToConstant: 44),
            searchButton.heightAnchor.constraint(equalToConstant: 44),

            searchField.leadingAnchor.constraint(equalTo: backButton.trailingAnchor, constant: 2),
            searchField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            searchField.centerYAnchor.constraint(equalTo: centerYAnchor),
            searchField.heightAnchor.constraint(equalToConstant: 34),

            switcherButton.centerXAnchor.constraint(equalTo: centerXAnchor),
            switcherButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            switcherButton.leadingAnchor.constraint(greaterThanOrEqualTo: backButton.trailingAnchor, constant: 4),
            switcherButton.trailingAnchor.constraint(lessThanOrEqualTo: searchButton.leadingAnchor, constant: -4),

            titleLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            titleLabel.leadingAnchor.constraint(greaterThanOrEqualTo: backButton.trailingAnchor, constant: 8),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: searchButton.leadingAnchor, constant: -8),

            separator.leadingAnchor.constraint(equalTo: leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor),
            separator.bottomAnchor.constraint(equalTo: bottomAnchor),
            separator.heightAnchor.constraint(equalToConstant: pixel)
        ])

        queue.submit = { [weak self] id, value, done in
            guard let self, let panel = self.panel, let send = self.send else { done(false); return }
            send(panel.token, id, value, done)
        }
        queue.onEditFailure = { [weak self] in
            self?.searchField.text = self?.panel?.search?.value ?? ""
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: isHidden ? 0 : Self.barHeight)
    }

    func apply(_ next: ConsoleWorkspacePanel?, documentBarVisible: Bool) {
        let previousSection = panel?.activeSection
        let nextSection = next?.activeSection
        let sectionChanged = nextSection != previousSection
        if sectionChanged || next == nil {
            queue.reset()
            if nextSection != "search" {
                searchField.resignFirstResponder()
            }
        }
        panel = next
        suppressedByDocumentBar = documentBarVisible
        updateVisibility()
        if !queue.editing && !searchField.isFirstResponder {
            searchField.text = next?.search?.value ?? ""
        }
        refresh()
        if sectionChanged, nextSection == "search", next?.search != nil, !isHidden, isInteractive {
            searchField.becomeFirstResponder()
        }
    }

    func setDocumentBarVisible(_ visible: Bool) {
        guard suppressedByDocumentBar != visible else { return }
        suppressedByDocumentBar = visible
        if visible {
            searchField.resignFirstResponder()
        }
        updateVisibility()
    }

    private func updateVisibility() {
        let shouldHide = panel == nil || suppressedByDocumentBar
        guard isHidden != shouldHide else { return }
        isHidden = shouldHide
        invalidateIntrinsicContentSize()
        onVisibilityChanged?()
    }

    private func refresh() {
        guard let panel else {
            switcherButton.menu = nil
            searchField.isHidden = true
            return
        }
        let active = panel.activeSection
        let sections = panel.launcher.filter { $0.id != "search" }
        let searchControl = panel.launcher.first { $0.id == "search" }
        let isSearch = active == "search"
        let inlineSearch = isSearch ? panel.search : nil

        backButton.accessibilityLabel = panel.close.label
        backButton.isEnabled = isInteractive && panel.close.enabled

        if let inlineSearch {
            searchField.isHidden = false
            searchField.placeholder = inlineSearch.placeholder
            searchField.accessibilityLabel = inlineSearch.placeholder
            searchField.isEnabled = isInteractive
            titleLabel.isHidden = true
            switcherButton.isHidden = true
            switcherButton.menu = nil
            searchButton.isHidden = true
            searchButton.isEnabled = false
            return
        }

        searchField.isHidden = true
        let displayTitle = panel.title
        let activeBadge = panel.badge ?? sections.first(where: { $0.isSelected || $0.id == active })?.badge
        titleLabel.text = displayTitle
        titleLabel.isHidden = !isSearch && !sections.isEmpty

        switcherButton.isHidden = isSearch || sections.isEmpty
        switcherButton.isEnabled = isInteractive
        if var config = switcherButton.configuration {
            var attributed = AttributedString(displayTitle)
            attributed.font = .preferredFont(forTextStyle: .headline)
            if let activeBadge, !activeBadge.isEmpty {
                var badgePart = AttributedString("  " + activeBadge)
                badgePart.font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
                badgePart.foregroundColor = .systemBlue
                attributed.append(badgePart)
            }
            config.attributedTitle = attributed
            switcherButton.configuration = config
        }
        switcherButton.accessibilityLabel = if let activeBadge, !activeBadge.isEmpty {
            "\(displayTitle), \(activeBadge)"
        } else {
            displayTitle
        }
        if !sections.isEmpty && !isSearch {
            let actions = sections.map { item in
                let itemTitle = if let badge = item.badge, !badge.isEmpty {
                    "\(item.label) (\(badge))"
                } else {
                    item.label
                }
                return UIAction(
                    title: itemTitle,
                    image: Self.sectionSymbol(item.id),
                    identifier: UIAction.Identifier(item.id),
                    attributes: item.enabled ? [] : [.disabled],
                    state: (item.isSelected || item.id == active) ? .on : .off
                ) { [weak self] _ in
                    self?.queue.enqueue(item.id)
                }
            }
            switcherButton.menu = UIMenu(children: actions)
        } else {
            switcherButton.menu = nil
        }

        if let searchControl, !isSearch {
            searchButton.isHidden = false
            searchButton.accessibilityLabel = searchControl.label
            searchButton.isEnabled = isInteractive && searchControl.enabled
        } else {
            searchButton.isHidden = true
            searchButton.isEnabled = false
        }
    }

    @objc private func searchChanged() {
        guard let search = panel?.search, searchField.markedTextRange == nil else { return }
        queue.enqueue(search.id, value: searchField.text ?? "")
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        searchField.resignFirstResponder()
        if let submit = panel?.search?.submit, submit.enabled {
            queue.enqueue(submit.id)
        }
        return true
    }

    private static func sectionSymbol(_ id: String) -> UIImage? {
        switch id {
        case "files": UIImage(systemName: "folder")
        case "changes": UIImage(systemName: "square.and.pencil")
        case "github": UIImage(systemName: "arrow.triangle.branch")
        case "jobs": UIImage(systemName: "clock")
        case "workflows": UIImage(systemName: "square.grid.2x2")
        default: nil
        }
    }
}

struct ConsoleWorkspaceBody: View {
    let content: ConsoleToolForm?

    var body: some View {
        Group {
            if let content {
                content
            } else {
                Text("None")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
    }
}
