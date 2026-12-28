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

    var activeKind: TabKind? {
        tabs.first(where: \.active)?.kind
    }

    var searchControl: Control? {
        guard activeKind != .search else { return nil }
        return launcher.first { $0.id == "search" }
    }

    var overflowControls: [Control] {
        launcher.filter { $0.id != "search" }
    }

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

/// Single-row native header over Web-backed workspace views (Files, Changes, Search),
/// matching ConsoleDocumentBar's [‹] Title [🔍] [⋯] grammar.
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

    private func overflowMenu(for panel: ConsoleWorkspacePanel) -> UIMenu {
        let token = panel.token
        let activeID = panel.activeKind?.rawValue
        let items = panel.overflowControls.map { control in
            UIAction(
                title: control.label,
                image: UIImage(systemName: ConsoleWorkspacePanel.launcherSymbol(control.id)),
                attributes: control.disabled ? .disabled : [],
                state: control.id == activeID ? .on : .off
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

        titleLabel.text = panel.title.isEmpty ? String(localized: "Workspaces") : panel.title
        row.addArrangedSubview(titleLabel)

        if let search = panel.searchControl {
            let find = iconButton("magnifyingglass", label: search.label, enabled: search.enabled) { [weak self] in
                self?.perform?(token, search.id)
            }
            row.addArrangedSubview(find)
        }

        if !panel.overflowControls.isEmpty {
            let more = iconButton("ellipsis.circle", label: String(localized: "More"))
            more.menu = overflowMenu(for: panel)
            more.showsMenuAsPrimaryAction = true
            row.addArrangedSubview(more)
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
            HStack(spacing: 0) {
                Button { perform(state.close.id) } label: {
                    Image(systemName: "chevron.backward")
                        .font(.body.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(!state.close.enabled)
                .accessibilityLabel(Text(verbatim: state.close.label))

                Text(verbatim: state.title.isEmpty ? String(localized: "Workspaces") : state.title)
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)

                if let search = state.searchControl {
                    Button { perform(search.id) } label: {
                        Image(systemName: "magnifyingglass")
                            .font(.body)
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!search.enabled)
                    .accessibilityLabel(Text(verbatim: search.label))
                }

                let activeID = state.activeKind?.rawValue
                if !state.overflowControls.isEmpty {
                    Menu {
                        ForEach(state.overflowControls, id: \.id) { control in
                            Button {
                                perform(control.id)
                            } label: {
                                if control.id == activeID {
                                    Label(control.label, systemImage: "checkmark")
                                } else {
                                    Label(control.label, systemImage: ConsoleWorkspacePanel.launcherSymbol(control.id))
                                }
                            }
                            .disabled(control.disabled)
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.body)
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
