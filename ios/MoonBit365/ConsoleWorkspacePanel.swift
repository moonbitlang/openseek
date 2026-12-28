import SwiftUI
import UIKit

struct ConsoleWorkspacePanel: Decodable {
    typealias Control = ConsoleSettings.Control

    enum TabKind: String, Decodable {
        case files, changes, search, github, jobs, workflows, file, diff

        var webContent: Bool {
            switch self {
            case .files, .changes, .search, .file, .diff: true
            case .github, .jobs, .workflows: false
            }
        }
    }

    struct Tab: Decodable, Identifiable {
        let id, label: String
        let kind: TabKind
        let active, closeable: Bool
        let closeAction: String?
    }

    struct Confirmation: Decodable {
        let title, message: String
        let actions: [Control]
    }

    let token, title: String
    let close: Control
    let tabs: [Tab]
    let launcher: [Control]
    let content: [ConsoleToolPage.Item]
    let confirmation: Confirmation?

    static func launcherSymbol(_ id: String) -> String {
        switch id {
        case "files": "folder"
        case "changes": "square.and.pencil"
        case "search": "magnifyingglass"
        case "github": "arrow.triangle.branch"
        case "jobs": "clock"
        case "workflows": "square.grid.2x2"
        default: "ellipsis.circle"
        }
    }
}

/// Single-row native header over Web-backed workspace views (Files, Changes, Search).
@MainActor final class ConsoleWorkspaceBar: UIView {
    static let barHeight: CGFloat = 46

    var perform: ((String, String) -> Void)?
    var isInteractive = true {
        didSet { if isInteractive != oldValue { refresh() } }
    }
    private var state: ConsoleWorkspacePanel?
    private let row = UIStackView()
    private let titleLabel = UILabel()
    private let separator = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isHidden = true
        backgroundColor = .systemBackground
        row.alignment = .center
        row.spacing = 2
        addSubview(row)
        separator.backgroundColor = .separator
        addSubview(separator)
        titleLabel.font = .preferredFont(forTextStyle: .headline)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.lineBreakMode = .byTruncatingMiddle
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.accessibilityTraits = .header
    }

    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: isHidden ? 0 : Self.barHeight)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let pixel = 1 / max(traitCollection.displayScale, 1)
        row.frame = CGRect(x: 6, y: 0, width: bounds.width - 12, height: Self.barHeight)
        separator.frame = CGRect(x: 0, y: bounds.height - pixel, width: bounds.width, height: pixel)
    }

    func apply(_ next: ConsoleWorkspacePanel?) {
        state = next
        let wasHidden = isHidden
        isHidden = next == nil
        if isHidden != wasHidden { invalidateIntrinsicContentSize() }
        refresh()
    }

    private func iconButton(_ symbol: String, label: String, enabled: Bool = true, action: (() -> Void)? = nil) -> UIButton {
        let button = UIButton(type: .system, primaryAction: action.map { tap in UIAction { _ in tap() } })
        button.setImage(UIImage(systemName: symbol), for: .normal)
        button.tintColor = .label
        button.accessibilityLabel = label
        button.isEnabled = isInteractive && enabled
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: 44),
            button.heightAnchor.constraint(equalToConstant: 44)
        ])
        return button
    }

    private func tabMenu(for panel: ConsoleWorkspacePanel) -> UIMenu {
        let token = panel.token
        let switchActions = panel.tabs.map { tab in
            UIAction(
                title: tab.label,
                state: tab.active ? .on : .off
            ) { [weak self] _ in
                self?.perform?(token, tab.id)
            }
        }
        var sections: [UIMenuElement] = [UIMenu(options: .displayInline, children: switchActions)]
        if let active = panel.tabs.first(where: \.active), active.closeable, let closeID = active.closeAction {
            let closeCurrent = UIAction(
                title: String(localized: "Close") + " “\(active.label)”",
                image: UIImage(systemName: "xmark"),
                attributes: .destructive
            ) { [weak self] _ in
                self?.perform?(token, closeID)
            }
            sections.append(UIMenu(options: .displayInline, children: [closeCurrent]))
        }
        return UIMenu(children: sections)
    }

    private func launcherMenu(for panel: ConsoleWorkspacePanel) -> UIMenu {
        let token = panel.token
        let items = panel.launcher.map { control in
            UIAction(
                title: control.label,
                image: UIImage(systemName: ConsoleWorkspacePanel.launcherSymbol(control.id)),
                attributes: control.disabled ? .disabled : []
            ) { [weak self] _ in
                self?.perform?(token, control.id)
            }
        }
        return UIMenu(children: items)
    }

    private func refresh() {
        for view in row.arrangedSubviews { view.removeFromSuperview() }
        guard let panel = state else { return }
        let token = panel.token
        let back = iconButton(
            "chevron.backward",
            label: panel.close.label.isEmpty ? String(localized: "Back") : panel.close.label,
            enabled: panel.close.enabled
        ) { [weak self] in
            self?.perform?(token, panel.close.id)
        }
        row.addArrangedSubview(back)

        let displayTitle = panel.title.isEmpty ? String(localized: "Workspaces") : panel.title
        if panel.tabs.count > 1 {
            var config = UIButton.Configuration.plain()
            config.baseForegroundColor = .label
            config.image = UIImage(
                systemName: "chevron.up.chevron.down",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
            )
            config.imagePlacement = .trailing
            config.imagePadding = 5
            config.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4)
            var attributed = AttributedString(displayTitle)
            attributed.font = .preferredFont(forTextStyle: .headline)
            config.attributedTitle = attributed
            let switcher = UIButton(configuration: config)
            switcher.titleLabel?.lineBreakMode = .byTruncatingMiddle
            switcher.contentHorizontalAlignment = .leading
            switcher.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            switcher.setContentHuggingPriority(.defaultLow, for: .horizontal)
            switcher.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
            switcher.isEnabled = isInteractive
            switcher.menu = tabMenu(for: panel)
            switcher.showsMenuAsPrimaryAction = true
            row.addArrangedSubview(switcher)
        } else {
            titleLabel.text = displayTitle
            row.addArrangedSubview(titleLabel)
        }

        if !panel.launcher.isEmpty {
            let add = iconButton("plus", label: String(localized: "More"))
            add.menu = launcherMenu(for: panel)
            add.showsMenuAsPrimaryAction = true
            row.addArrangedSubview(add)
        }
    }
}

/// Full-screen native SwiftUI surface for non-Web workspace tabs (GitHub, Jobs, Workflows).
struct ConsoleWorkspaceScreen: View {
    let state: ConsoleWorkspacePanel
    let perform: (String) -> Void
    let edit: (String, String) -> Void

    var body: some View {
        Group {
            if state.content.isEmpty {
                GeometryReader { bounds in
                    ScrollView {
                        Text("None")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: bounds.size.height)
                    }
                }
                .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
            } else {
                ConsoleToolForm(
                    page: ConsoleToolPage(token: state.token, items: state.content),
                    domain: .workspacePanel,
                    perform: perform,
                    edit: edit
                )
            }
        }
        .consoleBar(edge: .top) {
            HStack(spacing: 4) {
                Button { perform(state.close.id) } label: {
                    Image(systemName: "chevron.backward")
                        .font(.body.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(!state.close.enabled)
                .accessibilityLabel(Text(verbatim: state.close.label))

                let displayTitle = state.title.isEmpty ? String(localized: "Workspaces") : state.title
                if state.tabs.count > 1 {
                    Menu {
                        ForEach(state.tabs) { tab in
                            Button {
                                perform(tab.id)
                            } label: {
                                if tab.active {
                                    Label(tab.label, systemImage: "checkmark")
                                } else {
                                    Text(verbatim: tab.label)
                                }
                            }
                        }
                        if let active = state.tabs.first(where: \.active), active.closeable, let closeID = active.closeAction {
                            Divider()
                            Button(role: .destructive) {
                                perform(closeID)
                            } label: {
                                Label(String(localized: "Close") + " “\(active.label)”", systemImage: "xmark")
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text(verbatim: displayTitle)
                                .font(.headline)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                } else {
                    Text(verbatim: displayTitle)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityAddTraits(.isHeader)
                }

                if !state.launcher.isEmpty {
                    Menu {
                        ForEach(state.launcher, id: \.id) { control in
                            Button {
                                perform(control.id)
                            } label: {
                                Label(control.label, systemImage: ConsoleWorkspacePanel.launcherSymbol(control.id))
                            }
                            .disabled(control.disabled)
                        }
                    } label: {
                        Image(systemName: "plus")
                            .font(.body.weight(.medium))
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("More"))
                }
            }
            .padding(.horizontal, 6)
            .frame(minHeight: ConsoleWorkspaceBar.barHeight)
        }
    }
}
