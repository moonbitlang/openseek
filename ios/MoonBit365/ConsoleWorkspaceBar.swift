import SwiftUI
import UIKit

struct ConsoleWorkspacePanel: Decodable {
    typealias Control = ConsoleSettings.Control
    enum Section: String, Decodable, Equatable {
        case files, changes, search, github, jobs, workflows, file, diff
    }
    struct Search: Decodable, Equatable {
        let id, placeholder, value: String
        let submit: Control
    }
    struct WorkspaceList: Decodable, Equatable {
        struct Row: Decodable, Equatable, Identifiable {
            let id, title: String
            let detail: String?
            let monoDetail: Bool
            let icon: String
            let indent: Int
            let badge: String?
            let badgeTone: String?
            let disclosure: String
            let loading: Bool
            let enabled: Bool
        }
        struct Group: Decodable, Equatable {
            let title: String?
            let rows: [Row]
        }
        let loading: Bool
        let empty: String?
        let error: String?
        let groups: [Group]
    }
    struct Confirmation: Decodable, Equatable {
        let title, message: String
        let actions: [Control]
    }

    private enum CodingKeys: String, CodingKey {
        case token, title, section, badge, close, launcher, search, list, content, confirmation
    }

    let token, title: String
    let section: Section?
    let badge: String?
    let close: Control
    let launcher: [Control]
    let search: Search?
    let list: WorkspaceList?
    let contentPage: ConsoleToolPage?
    let confirmation: Confirmation?

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedToken = try container.decode(String.self, forKey: .token)
        token = decodedToken
        title = try container.decode(String.self, forKey: .title)
        section = try container.decodeIfPresent(Section.self, forKey: .section)
        let rawBadge = try container.decodeIfPresent(String.self, forKey: .badge)
        badge = rawBadge?.isEmpty == true ? nil : rawBadge
        close = try container.decode(Control.self, forKey: .close)
        launcher = try container.decode([Control].self, forKey: .launcher)
        search = try container.decodeIfPresent(Search.self, forKey: .search)
        list = try container.decodeIfPresent(WorkspaceList.self, forKey: .list)
        let items = try container.decode([ConsoleToolPage.Item].self, forKey: .content)
        contentPage = items.isEmpty ? nil : ConsoleToolPage(token: decodedToken, items: items)
        confirmation = try container.decodeIfPresent(Confirmation.self, forKey: .confirmation)
    }

    var activeSection: String {
        section?.rawValue ?? launcher.first(where: \.isSelected)?.id ?? "files"
    }

    static func rendersNativeBody(for page: String?) -> Bool {
        switch page {
        case "files", "changes", "search", "github", "jobs", "workflows": true
        default: false
        }
    }
}

/// Single-row 56pt native Liquid Glass workspace header matching `ConsoleSkillsBar` and `ConsoleDocumentBar`.
@MainActor final class ConsoleWorkspaceBar: UIView, UITextFieldDelegate {
    typealias Control = ConsoleWorkspacePanel.Control
    static let barHeight: CGFloat = ConsoleDocumentBar.barHeight
    private static let horizontalInset: CGFloat = 16
    private static let controlHeight: CGFloat = 44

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
    private let switcherButton = ConsoleWorkspaceBar.makeSectionSwitcherButton(accessibilityIdentifier: "workspace.switcher")
    private let titleLabel = UILabel()
    private let trailingBackdrop = ConsoleChatHeaderBackdrop()
    private let searchButton = UIButton(type: .system)
    private let searchBackdrop = ConsoleChatHeaderBackdrop()
    private let searchField = UITextField.makeConsoleSearchField(accessibilityIdentifier: "workspace.searchField")

    override init(frame: CGRect) {
        super.init(frame: frame)
        isHidden = true
        backgroundColor = .systemGroupedBackground

        let backSymbol = UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        backButton.configuration = .consoleIcon(UIImage(systemName: "chevron.backward", withConfiguration: backSymbol))
        backButton.accessibilityIdentifier = "workspace.close"
        backButton.translatesAutoresizingMaskIntoConstraints = false
        backButton.addAction(UIAction { [weak self] _ in
            guard let self, let id = self.panel?.close.id else { return }
            self.searchField.resignFirstResponder()
            self.queue.enqueue(id)
        }, for: .primaryActionTriggered)

        switcherButton.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = .preferredFont(forTextStyle: .headline)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .label
        titleLabel.textAlignment = .center
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.accessibilityTraits = .header
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        trailingBackdrop.translatesAutoresizingMaskIntoConstraints = false
        searchButton.configuration = .consolePlainIcon("magnifyingglass", pointSize: 15, weight: .medium)
        searchButton.accessibilityIdentifier = "workspace.search"
        searchButton.translatesAutoresizingMaskIntoConstraints = false
        searchButton.addAction(UIAction { [weak self] _ in
            guard let self, let search = self.panel?.launcher.first(where: { $0.id == "search" }) else { return }
            self.queue.enqueue(search.id)
        }, for: .primaryActionTriggered)

        searchBackdrop.translatesAutoresizingMaskIntoConstraints = false
        searchField.delegate = self
        searchField.addTarget(self, action: #selector(searchChanged), for: .editingChanged)
        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.isHidden = true

        for subview in [backButton, switcherButton, titleLabel, trailingBackdrop, searchButton, searchBackdrop, searchField] {
            addSubview(subview)
        }

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Self.barHeight),
            backButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.horizontalInset),
            backButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            backButton.widthAnchor.constraint(equalToConstant: Self.controlHeight),
            backButton.heightAnchor.constraint(equalToConstant: Self.controlHeight),

            trailingBackdrop.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.horizontalInset),
            trailingBackdrop.centerYAnchor.constraint(equalTo: centerYAnchor),
            trailingBackdrop.widthAnchor.constraint(equalToConstant: Self.controlHeight),
            trailingBackdrop.heightAnchor.constraint(equalToConstant: Self.controlHeight),

            searchButton.leadingAnchor.constraint(equalTo: trailingBackdrop.leadingAnchor),
            searchButton.trailingAnchor.constraint(equalTo: trailingBackdrop.trailingAnchor),
            searchButton.topAnchor.constraint(equalTo: trailingBackdrop.topAnchor),
            searchButton.bottomAnchor.constraint(equalTo: trailingBackdrop.bottomAnchor),

            searchBackdrop.leadingAnchor.constraint(equalTo: backButton.trailingAnchor, constant: 8),
            searchBackdrop.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.horizontalInset),
            searchBackdrop.centerYAnchor.constraint(equalTo: centerYAnchor),
            searchBackdrop.heightAnchor.constraint(equalToConstant: Self.controlHeight),

            searchField.leadingAnchor.constraint(equalTo: searchBackdrop.leadingAnchor, constant: 6),
            searchField.trailingAnchor.constraint(equalTo: searchBackdrop.trailingAnchor, constant: -6),
            searchField.centerYAnchor.constraint(equalTo: searchBackdrop.centerYAnchor),
            searchField.heightAnchor.constraint(equalToConstant: 36),

            switcherButton.centerXAnchor.constraint(equalTo: centerXAnchor),
            switcherButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            switcherButton.leadingAnchor.constraint(greaterThanOrEqualTo: backButton.trailingAnchor, constant: 6),
            switcherButton.trailingAnchor.constraint(lessThanOrEqualTo: trailingBackdrop.leadingAnchor, constant: -6),

            titleLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            titleLabel.leadingAnchor.constraint(greaterThanOrEqualTo: backButton.trailingAnchor, constant: 10),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingBackdrop.leadingAnchor, constant: -10)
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

    func resetQueue() {
        queue.reset()
        searchField.resignFirstResponder()
    }

    func perform(_ id: String) {
        searchField.resignFirstResponder()
        queue.enqueue(id)
    }

    func edit(_ id: String, value: String) {
        queue.enqueue(id, value: value)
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
            searchBackdrop.isHidden = true
            searchField.isHidden = true
            trailingBackdrop.isHidden = true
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
            searchBackdrop.isHidden = false
            searchField.isHidden = false
            searchField.placeholder = inlineSearch.placeholder
            searchField.accessibilityLabel = inlineSearch.placeholder
            searchField.isEnabled = isInteractive
            titleLabel.isHidden = true
            switcherButton.isHidden = true
            switcherButton.menu = nil
            trailingBackdrop.isHidden = true
            searchButton.isHidden = true
            searchButton.isEnabled = false
            return
        }

        searchBackdrop.isHidden = true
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
            switcherButton.menu = Self.sectionMenu(sections: sections, activeSection: active) { [weak self] id in
                self?.queue.enqueue(id)
            }
        } else {
            switcherButton.menu = nil
        }

        if let searchControl, !isSearch {
            trailingBackdrop.isHidden = false
            searchButton.isHidden = false
            searchButton.accessibilityLabel = searchControl.label
            searchButton.isEnabled = isInteractive && searchControl.enabled
        } else {
            trailingBackdrop.isHidden = true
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

    static func makeSectionSwitcherButton(accessibilityIdentifier: String) -> UIButton {
        let button = UIButton(type: .system)
        var config = UIButton.Configuration.plain()
        config.baseForegroundColor = .label
        config.titleLineBreakMode = .byTruncatingMiddle
        config.imagePlacement = .trailing
        config.imagePadding = 5
        config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 10, bottom: 6, trailing: 10)
        config.image = UIImage(
            systemName: "chevron.down",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        )
        button.configuration = config
        button.showsMenuAsPrimaryAction = true
        button.accessibilityIdentifier = accessibilityIdentifier
        return button
    }

    static func sectionMenu(
        sections: [Control],
        activeSection: String?,
        enqueue: @escaping (String) -> Void
    ) -> UIMenu {
        let actions = sections.map { item in
            let itemTitle = if let badge = item.badge, !badge.isEmpty {
                "\(item.label) (\(badge))"
            } else {
                item.label
            }
            let isSelected = item.isSelected || (activeSection != nil && item.id == activeSection)
            return UIAction(
                title: itemTitle,
                image: sectionSymbol(item.id),
                identifier: UIAction.Identifier(item.id),
                attributes: item.enabled ? [] : [.disabled],
                state: isSelected ? .on : .off
            ) { _ in
                enqueue(item.id)
            }
        }
        return UIMenu(children: actions)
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
    let list: ConsoleWorkspacePanel.WorkspaceList?
    let content: ConsoleToolForm?
    let perform: (String) -> Void

    var body: some View {
        if let list {
            workspaceListView(list)
        } else if let content {
            content
        } else {
            Text("None")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        }
    }

    @ViewBuilder
    private func workspaceListView(_ list: ConsoleWorkspacePanel.WorkspaceList) -> some View {
        let groupedBackground = Color(uiColor: .systemGroupedBackground)
        if !list.groups.isEmpty {
            ConsoleForm(background: groupedBackground, spacing: 18) {
                if let error = list.error, !error.isEmpty {
                    errorBanner(error)
                }
                ForEach(Array(list.groups.enumerated()), id: \.offset) { _, group in
                    VStack(alignment: .leading, spacing: 8) {
                        if let title = group.title, !title.isEmpty {
                            Text(verbatim: title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 12)
                                .accessibilityAddTraits(.isHeader)
                        }
                        LazyVStack(spacing: 0) {
                            ForEach(Array(group.rows.enumerated()), id: \.element.id) { index, row in
                                if index > 0 {
                                    let indent = CGFloat(min(max(row.indent, 0), 6)) * 16
                                    Divider().padding(.leading, 52 + indent)
                                }
                                workspaceRowButton(row)
                            }
                        }
                        .consoleGroup()
                    }
                }
            }
        } else if list.loading {
            VStack(spacing: 12) {
                if let error = list.error, !error.isEmpty {
                    errorBanner(error).padding(.horizontal, 16)
                }
                ProgressView()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(groupedBackground.ignoresSafeArea())
        } else {
            VStack(spacing: 12) {
                if let error = list.error, !error.isEmpty {
                    errorBanner(error).padding(.horizontal, 16)
                }
                if let empty = list.empty, !empty.isEmpty {
                    Text(verbatim: empty)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                } else if list.error == nil {
                    Text("None")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(groupedBackground.ignoresSafeArea())
        }
    }

    private func errorBanner(_ message: String) -> some View {
        Label {
            Text(verbatim: message).textSelection(.enabled)
        } icon: {
            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red)
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .consoleGlass(in: RoundedRectangle(cornerRadius: 20))
    }

    private func workspaceRowButton(_ row: ConsoleWorkspacePanel.WorkspaceList.Row) -> some View {
        let isFolder = row.icon == "folder" || row.icon == "folderOpen"
        let indent = CGFloat(min(max(row.indent, 0), 6)) * 16
        return Button {
            perform(row.id)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: Self.rowSymbol(row.icon))
                    .font(.system(size: 17, weight: .regular))
                    .foregroundStyle(isFolder ? Color.accentColor : Color.secondary)
                    .frame(width: 20, alignment: .center)

                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: row.title)
                        .font(isFolder ? .body.weight(.medium) : .body)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let detail = row.detail, !detail.isEmpty {
                        Text(verbatim: detail)
                            .font(row.monoDetail ? .caption.monospaced() : .caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }

                Spacer(minLength: 4)

                if let badge = row.badge, !badge.isEmpty {
                    statusBadge(badge, tone: row.badgeTone)
                }

                if row.loading {
                    ProgressView().controlSize(.small)
                } else if row.disclosure == "expanded" {
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                } else if row.disclosure == "collapsed" || row.disclosure == "chevron" {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.leading, 20 + indent)
            .padding(.trailing, 18)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!row.enabled)
        .opacity(row.enabled ? 1 : 0.4)
        .accessibilityIdentifier("workspace.row." + row.id)
    }

    private func statusBadge(_ text: String, tone: String?) -> some View {
        let (bg, fg): (Color, Color) = switch tone {
        case "added": (Color.green.opacity(0.15), .green)
        case "deleted": (Color.red.opacity(0.15), .red)
        case "modified": (Color.accentColor.opacity(0.15), .accentColor)
        default: (Color(uiColor: .tertiarySystemFill), .secondary)
        }
        return Text(verbatim: text)
            .font(.caption2.monospaced().weight(.semibold))
            .foregroundStyle(fg)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(bg, in: Capsule())
    }

    private static func rowSymbol(_ icon: String) -> String {
        switch icon {
        case "folderOpen": "folder.fill"
        case "folder": "folder"
        case "pdf": "doc.richtext"
        case "slides": "rectangle.on.rectangle"
        case "sheet": "tablecells"
        case "word": "doc.text"
        case "image": "photo"
        case "markdown": "doc.plaintext"
        case "code": "chevron.left.forwardslash.chevron.right"
        case "refresh": "arrow.clockwise"
        default: "doc"
        }
    }
}
