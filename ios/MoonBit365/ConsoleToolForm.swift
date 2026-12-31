import SwiftUI
import UniformTypeIdentifiers

struct ConsoleToolPage: Decodable {
    final class Item: Decodable {
        enum Kind: String, Decodable {
            case navigation, section, text, badge, notice, button, toggle, field, picker, archive, document, link, file, share, skillCard
        }
        let kind: Kind
        let title: String
        let id, detail, input, value, copy, url: String?
        let enabled, danger, error, on, hasValue, pending: Bool?
        let options: [ConsoleSettingsAppearance.Option]?
        let close: ConsoleSettings.Control?
        let maxBytes: Int?
        let tooLarge, copied: String?
        let archive: ConsoleSettings.Archive?
        let preview, badge, progress, primary: Item?
        let menu: [Item]?

        var linkURL: URL? {
            guard let url, let target = URL(string: url), target.host != nil,
                  ["https", "http"].contains(target.scheme?.lowercased()) else { return nil }
            return target
        }
    }

    let token: String
    let items: [Item]

    struct Group {
        var title: String?
        var rows: [Item] = []
    }

    var refresh: Item? {
        guard items.first?.kind == .navigation else { return nil }
        return items.first { $0.kind == .button && $0.id == "refresh" }
    }

    struct Layout {
        var search: Item?
        var clearFilters: Item?
        var filters: [Item] = []
        var repositoryActions: [Item] = []
        var scheduleSource: Item?
        var newSchedule: Item?
        var scheduleSaves: [Item] = []
        var groups: [Group] = []
        var skills: [Item] = []
    }

    func layout(for domain: MobileCommand.Control) -> Layout {
        var layout = Layout()
        let refreshID = refresh?.id
        var groups: [Group] = []
        for item in items {
            switch item.kind {
            case .navigation, .archive, .notice: continue
            case .button where item.id == refreshID: continue
            case .button where domain == .settingsGeneral && item.id == "test": continue
            case .picker where domain == .schedules && item.id == "source": layout.scheduleSource = item
            case .button where domain == .schedules && item.id == "new": layout.newSchedule = item
            case .button where domain == .schedules && (item.id == "save" || item.id == "saveRun"):
                layout.scheduleSaves.append(item)
            case .skillCard: layout.skills.append(item)
            case .section: groups.append(Group(title: item.title))
            default:
                if groups.isEmpty { groups.append(Group()) }
                groups[groups.count - 1].rows.append(item)
            }
        }

        // Only the leading search section owns filters. Editor forms keep
        // their original order, including any pickers with the same names.
        if let search = groups.first?.rows.first(where: { $0.id == "query" && $0.input == "search" }) {
            layout.search = search
            groups[0].rows.removeAll { item in
                if item.kind == .button && item.id == "clear" {
                    layout.clearFilters = item
                    return true
                }
                if item.kind == .picker && ["library", "status", "owner"].contains(item.id) {
                    layout.filters.append(item)
                    return true
                }
                return item.id == search.id
            }
            // GitHub sends the selected repository name just before the branch
            // picker, followed by optional pagination and the import action.
            let rows = groups[0].rows
            if layout.filters.contains(where: { $0.id == "owner" }),
               let branch = rows.firstIndex(where: { $0.id == "branch" && $0.kind == .picker }), branch > 0,
               rows[branch - 1].kind == .text, rows.last?.id == "confirm",
               rows[(branch + 1)...].dropLast().allSatisfy({ $0.id == "more" }) {
                layout.repositoryActions = Array(rows[(branch - 1)...])
                groups[0].rows.removeSubrange((branch - 1)...)
            }
        }
        let skillTitleIndex = domain == .skillsContent ? groups.firstIndex { $0.title != nil } : nil
        for (index, group) in groups.enumerated() where index == skillTitleIndex || !group.rows.isEmpty {
            layout.groups.append(group)
        }
        return layout
    }
}

struct ConsoleToolForm: View {
    let page: ConsoleToolPage
    let domain: MobileCommand.Control
    let perform: (String) -> Void
    let edit: (String, String) -> Void
    @State private var pendingURL: (id: String, value: String)?

    // Editing the endpoint writes host settings. Send only the finished URL,
    // in the same queue as subsequent key edits, probes and saves.
    private func commitURL() {
        guard let pendingURL else { return }
        self.pendingURL = nil
        edit(pendingURL.id, pendingURL.value)
    }

    private func submit(_ id: String) {
        commitURL()
        perform(id)
    }

    var body: some View {
        if domain == .transfers, page.items.contains(where: { $0.kind == .file }) {
            importConversation
        } else if domain == .transfers, let access = page.githubAccess {
            ConsoleGitHubAccess(access: access, perform: perform)
        } else {
            form
        }
    }

    private var form: some View {
        let confirmation = page.items.last?.archive?.confirmation
        var layout = page.layout(for: domain)
        if domain == .settingsGeneral, let account = layout.groups.firstIndex(where: { group in
            group.rows.contains { $0.id == "signOut" || $0.id == "confirmDeleteAccount" }
        }) {
            let accountGroup = layout.groups.remove(at: account)
            layout.groups.append(accountGroup)
        }
        let controls = layout.repositoryActions
        let preferences = domain == .settingsGeneral || domain == .settingsData || domain == .settingsEngine
        return ConsoleForm(background: Color(uiColor: domain == .skillsContent ? .systemBackground : .systemGroupedBackground),
                           spacing: preferences ? 32 : 16) {
            if let search = layout.search {
                searchControls(search, filters: layout.filters)
            }
            if !layout.skills.isEmpty || layout.clearFilters != nil {
                HStack {
                    if !layout.skills.isEmpty {
                        Text("\(layout.skills.count) results").font(.subheadline).foregroundStyle(.secondary)
                    }
                    if let clear = layout.clearFilters {
                        Spacer()
                        row(clear).disabled(clear.enabled == false)
                    }
                }
            }
            if !controls.isEmpty && !pinsActions {
                rows(controls)
            }
            ForEach(Array(layout.groups.enumerated()), id: \.offset) { groupIndex, group in
                if group.rows.contains(where: { $0.id?.hasPrefix("select:") == true }) {
                    if let title = group.title { Text(verbatim: title).font(.headline).accessibilityAddTraits(.isHeader) }
                    ForEach(Array(group.rows.enumerated()), id: \.offset) { _, item in
                        row(item, repository: controls.first?.title)
                            .disabled(item.enabled == false)
                            .padding(.horizontal, 16).padding(.vertical, 6)
                            .consoleGlass(in: RoundedRectangle(cornerRadius: 20))
                    }
                } else if domain == .settingsGeneral {
                    general(group.rows)
                } else if domain == .settingsData {
                    privacySettings(group.rows)
                } else if domain == .skillsContent, let title = group.title {
                    skillDetails(title: title, items: group.rows,
                                 isSkillTitle: groupIndex == layout.groups.firstIndex(where: { $0.title != nil }))
                } else if group.rows.contains(where: { $0.kind == .field || $0.kind == .document || $0.kind == .picker }) {
                    if let title = group.title { Text(verbatim: title).font(.headline).accessibilityAddTraits(.isHeader) }
                    rows(group.rows)
                } else {
                    VStack(alignment: .leading, spacing: 9) {
                        if let title = group.title { Text(verbatim: title).font(.headline).accessibilityAddTraits(.isHeader) }
                        rows(group.rows)
                    }
                    .consoleCard()
                }
            }
            ForEach(layout.skills, id: \.preview?.id) { card in
                if let preview = card.preview, let id = preview.id {
                    skillRow(card, preview: preview, id: id)
                }
            }
            if let archive = page.items.last?.archive {
                ConsoleArchiveSettings(archive: archive, perform: perform, setFilter: edit)
            }
        }
        .consoleBar(edge: .bottom) {
            if pinsActions, let repository = controls.first, let confirm = controls.last, let id = confirm.id {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(verbatim: repository.title).font(.subheadline.weight(.semibold))
                            .lineLimit(1).truncationMode(.middle)
                        if let branch = controls.first(where: { $0.kind == .picker }) {
                            let more = controls.first { $0.id == "more" }
                            filter(branch, more: more)
                        }
                    }
                    Spacer(minLength: 0)
                    Button { submit(id) } label: {
                        Text(verbatim: confirm.title).font(.headline)
                            .padding(.horizontal, 8).frame(minHeight: 32)
                    }
                    .consoleButton(prominent: true).fixedSize(horizontal: true, vertical: false)
                    .disabled(confirm.enabled == false)
                    .accessibilityIdentifier("tool." + id)
                }
                .padding(.leading, 20).padding(.trailing, 14).padding(.top, 10).padding(.bottom, 4)
                .consoleGlass(in: RoundedRectangle(cornerRadius: 30))
                .padding(.horizontal, 16).padding(.vertical, 8)
            }
        }
        .consoleBar(edge: .top) {
            if let notice = page.items.first(where: { $0.kind == .notice }) {
                Label {
                    Text(verbatim: notice.title).textSelection(.enabled)
                } icon: {
                    Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red)
                }
                .font(.callout).frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .consoleGlass(in: RoundedRectangle(cornerRadius: 20))
                .padding(.horizontal, 16).padding(.vertical, 6)
            }
        }
        .alert(Text(verbatim: confirmation?.title ?? ""),
               isPresented: Binding(get: { confirmation != nil }, set: { _ in }),
               presenting: confirmation) { dialog in
            Button(role: .cancel) { perform(dialog.cancel.id) } label: { Text(verbatim: dialog.cancel.label) }
            Button(role: .destructive) { perform(dialog.confirm.id) } label: { Text(verbatim: dialog.confirm.label) }
                .disabled(dialog.confirm.disabled)
        } message: { dialog in
            Text(verbatim: dialog.message)
        }
    }

    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private var pinsActions: Bool { verticalSizeClass != .compact && !dynamicTypeSize.isAccessibilitySize }

    func rows(_ items: [ConsoleToolPage.Item], repository: String? = nil) -> some View {
        ForEach(Array(items.enumerated()), id: \.offset) { _, item in
            row(item, repository: repository)
                .id(item.id)
                .disabled(item.enabled == false)
        }
    }

    private func privacySettings(_ items: [ConsoleToolPage.Item]) -> some View {
        ForEach(Array(items.enumerated()), id: \.offset) { index, item in
            if item.error != true {
                VStack(alignment: .leading, spacing: 8) {
                    Group {
                        if item.kind == .toggle, let id = item.id {
                            toggle(item, id: id)
                                .padding(.horizontal, 20).padding(.vertical, 5)
                        } else if item.kind == .button, let id = item.id {
                            Button { submit(id) } label: {
                                HStack(spacing: 12) {
                                    Text(verbatim: item.title).multilineTextAlignment(.leading)
                                    Spacer(minLength: 0)
                                    Label("Retry", systemImage: "arrow.clockwise")
                                        .foregroundStyle(.secondary).layoutPriority(1)
                                }
                                .consoleSettingRow()
                            }
                            .buttonStyle(.plain).accessibilityIdentifier("tool." + id)
                        } else {
                            HStack(spacing: 12) {
                                Text(verbatim: item.title)
                                Spacer(minLength: 0)
                                if item.pending == true { ProgressView() }
                            }
                            .consoleSettingRow()
                        }
                    }
                    .disabled(item.enabled == false)
                    .consoleGroup()
                    if let detail = item.detail, !detail.isEmpty, item.pending != true {
                        Text(verbatim: detail).consoleFootnote()
                    }
                    if index + 1 < items.count, items[index + 1].error == true {
                        Text(verbatim: items[index + 1].title)
                            .font(.footnote).foregroundStyle(.red).padding(.horizontal, 20)
                    }
                }
            }
        }
    }

    private func general(_ items: [ConsoleToolPage.Item]) -> some View {
        ConsoleRows(items: items) { item in
            Group {
                if item.kind == .picker {
                    row(item)
                } else if item.kind == .button, let id = item.id {
                    Button(role: item.danger == true ? .destructive : nil) { submit(id) } label: {
                        HStack(spacing: 12) {
                            if id == "signOut" { Image(systemName: "rectangle.portrait.and.arrow.right") }
                            if id == "deleteAccount" { Image(systemName: "trash") }
                            Text(verbatim: item.title)
                        }
                        .foregroundStyle(item.danger == true ? Color.red : .primary)
                        .consoleSettingRow()
                    }
                    .buttonStyle(.plain).accessibilityIdentifier("tool." + id)
                } else {
                    row(item).padding(.horizontal, 20).padding(.vertical, 5)
                }
            }
            .disabled(item.enabled == false)
        }
    }

    private func searchControls(_ search: ConsoleToolPage.Item, filters: [ConsoleToolPage.Item]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(filters.filter { $0.id != "status" }, id: \.id) { item in
                filter(item, expanded: true)
            }
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                : AnyLayout(HStackLayout(spacing: 10))
            layout {
                row(search).disabled(search.enabled == false)
                if let status = filters.first(where: { $0.id == "status" }) {
                    filter(status).layoutPriority(1)
                }
            }
        }
    }

    private func filter(_ item: ConsoleToolPage.Item, expanded: Bool = false, more: ConsoleToolPage.Item? = nil) -> some View {
        ConsoleOptionMenu(title: item.title, options: item.options ?? [], select: submit,
                          expanded: expanded, more: more)
            .disabled(item.enabled == false)
            .accessibilityIdentifier("tool." + (item.id ?? ""))
    }

    @ViewBuilder private func skillDetails(title: String, items: [ConsoleToolPage.Item], isSkillTitle: Bool) -> some View {
        let badge = isSkillTitle && items.first?.kind == .badge ? items.first : nil
        let controls = items.dropFirst(badge == nil ? 0 : 1).filter { $0.kind != .document }
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: title).font(isSkillTitle ? .headline.monospaced().weight(.regular) : .headline)
                    .accessibilityAddTraits(.isHeader)
                if let badge { row(badge).fixedSize() }
            }
            ForEach(Array(controls.enumerated()), id: \.offset) { index, item in
                if item.kind == .text && item.error != true {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: item.title).font(.subheadline).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        detail(item)
                    }
                    .textSelection(.enabled)
                } else {
                    if index > 0 { Divider() }
                    row(item).disabled(item.enabled == false)
                }
            }
        }
        .padding(.vertical, 14).padding(.horizontal, 20).consoleGroup()
        rows(items.filter { $0.kind == .document })
    }

    private func skillRow(_ card: ConsoleToolPage.Item, preview: ConsoleToolPage.Item, id: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button { submit(id) } label: {
                    Text(verbatim: preview.title).font(.headline.monospaced().weight(.regular))
                        .multilineTextAlignment(.leading).consoleFormRow()
                }
                .buttonStyle(.plain).disabled(preview.enabled == false).accessibilityIdentifier("tool." + id)
                .accessibilityValue(Text(verbatim: preview.detail ?? ""))
                if let menu = card.menu, !menu.isEmpty {
                    Menu {
                        ForEach(menu, id: \.id) { item in
                            if let id = item.id {
                                Button(role: item.danger == true ? .destructive : nil) { submit(id) } label: {
                                    Text(verbatim: item.title)
                                }.disabled(item.enabled == false).accessibilityIdentifier("tool." + id)
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("Actions for \(preview.title)"))
                }
            }
            if let description = preview.detail, !description.isEmpty {
                Button { submit(id) } label: {
                    Text(verbatim: description).font(.subheadline)
                        .foregroundStyle(Color.primary.opacity(0.76))
                        .lineLimit(2)
                        .truncationMode(.tail)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(preview.enabled == false).accessibilityHidden(true)
            }
            HStack(alignment: .bottom, spacing: 8) {
                if let badge = card.badge { row(badge).padding([.leading, .bottom], 8) }
                if let progress = card.progress {
                    Text(verbatim: progress.title).font(.footnote).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true).padding(.bottom, 8)
                }
                Spacer(minLength: 0)
                if let item = card.primary, let id = item.id {
                    action(item, id: id, primary: true).disabled(item.enabled == false)
                }
            }
            .frame(minHeight: 44, alignment: .bottom)
        }
        .consoleCard()
    }

    private func toggle(_ item: ConsoleToolPage.Item, id: String) -> some View {
        Toggle(isOn: Binding(get: { item.on == true }, set: { _ in submit(id) })) {
            HStack {
                Text(verbatim: item.title)
                if item.pending == true { ProgressView() }
            }
        }
        .frame(minHeight: 44)
        .accessibilityIdentifier("tool." + id)
    }

    private func action(_ item: ConsoleToolPage.Item, id: String, primary: Bool = false) -> some View {
        Button(role: item.danger == true ? .destructive : nil) { submit(id) } label: {
            Text(verbatim: item.title).fixedSize(horizontal: false, vertical: true)
        }
        .buttonStyle(ConsoleActionStyle(primary: primary ||
            ["import", "confirm", "done", "save", "saveModel", "saveKey"].contains(id)))
        .accessibilityIdentifier("tool." + id)
    }

    private var importConversation: some View {
        ConsoleForm(spacing: 28) {
            if let file = page.items.first(where: { $0.kind == .file }) {
                row(file).disabled(file.enabled == false)
            }
            if let link = page.items.first(where: { $0.id == "link" }),
               let button = page.items.first(where: { $0.id == "import" }) {
                VStack(alignment: .leading, spacing: 10) {
                    let layout = dynamicTypeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .trailing, spacing: 8))
                        : AnyLayout(HStackLayout(spacing: 12))
                    layout {
                        row(link).disabled(link.enabled == false)
                        Button { submit("import") } label: {
                            Text(verbatim: button.title)
                        }
                        .buttonStyle(ConsoleActionStyle(primary: true))
                        .fixedSize(horizontal: !dynamicTypeSize.isAccessibilitySize, vertical: true)
                        .disabled(button.enabled == false)
                        .accessibilityIdentifier("tool.import")
                    }
                    .padding(.leading, 20).padding(.trailing, 8).padding(.vertical, 6)
                    .consoleGroup()
                    ForEach(Array(page.items.enumerated()), id: \.offset) { _, item in
                        if item.kind == .text {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(verbatim: item.title)
                                    .foregroundStyle(item.error == true ? Color.red : .secondary)
                                detail(item)
                            }
                            .font(.footnote).padding(.horizontal, 20)
                            .textSelection(.enabled)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private func row(_ item: ConsoleToolPage.Item, repository: String? = nil) -> some View {
        let title = Text(verbatim: item.title)
        switch item.kind {
        case .badge:
            title.font(.caption).foregroundStyle(.secondary)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 4))
        case .text:
            VStack(alignment: .leading, spacing: 4) {
                title
                detail(item)
            }
            .foregroundStyle(item.error == true ? Color.red : Color.primary)
            .textSelection(.enabled)
            .padding(.vertical, 8).consoleFormRow()
        case .link:
            if let url = item.linkURL {
                Link(destination: url) { Label { title } icon: { Image(systemName: "arrow.up.right") } }
                    .buttonStyle(.plain).consoleFormRow()
            }
        case .file:
            if let id = item.id, let limit = item.maxBytes {
                ConsoleImportFile(item: item, limit: limit) { edit(id, $0) }
            }
        case .share:
            if let value = item.value, let url = URL(string: value), url.host != nil,
               ["https", "http"].contains(url.scheme?.lowercased()) {
                ConsoleShareLink(item: item, url: url)
            }
        case .document:
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    title.font(.headline)
                    Spacer()
                    if let copy = item.copy, let source = item.value {
                        Button { UIPasteboard.general.string = source } label: {
                            Label { Text(verbatim: copy) } icon: { Image(systemName: "doc.on.doc") }
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }.labelStyle(.iconOnly).buttonStyle(.plain)
                    }
                }
                ConsoleSkillDocument(markdown: item.detail ?? "").fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 4)
            .consoleFormRow()
        case .button:
            if let id = item.id {
                if id.hasPrefix("select:") || id.hasPrefix("open:") {
                    let selected = repository.map { id == "select:" + $0 } ?? false
                    Button { submit(id) } label: {
                        HStack(spacing: 12) {
                            if id.hasPrefix("select:") {
                                Image(systemName: "arrow.triangle.branch").foregroundStyle(.secondary)
                            }
                            title.multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                            if id.hasPrefix("open:") {
                                Image(systemName: "chevron.forward").font(.footnote).foregroundStyle(.tertiary)
                            } else if selected {
                                Image(systemName: "checkmark").font(.body.weight(.semibold))
                            }
                        }
                        .consoleFormRow()
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("tool." + id)
                } else {
                    action(item, id: id)
                }
                detail(item)
            }
        case .toggle:
            if let id = item.id {
                VStack(alignment: .leading, spacing: 4) {
                    toggle(item, id: id)
                    detail(item)
                }
            }
        case .picker:
            if let id = item.id {
                let menu = ConsoleOptionMenu(title: item.title, options: item.options ?? [],
                                             select: submit, isSetting: true)
                    .accessibilityHint(Text(verbatim: item.detail ?? ""))
                    .accessibilityIdentifier("tool." + id)
                if domain == .settingsGeneral {
                    menu
                } else {
                    menu.consoleGroup()
                    if domain == .settingsEngine || domain == .apiSetup {
                        detail(item).padding(.horizontal, 20)
                    }
                }
            }
        case .field:
            if let id = item.id {
                VStack(alignment: .leading, spacing: 5) {
                    ConsoleToolField(item: item, endEditing: commitURL) { value in
                        if item.input == "url" {
                            pendingURL = value == item.value ? nil : (id, value)
                        } else {
                            commitURL()
                            edit(id, value)
                        }
                    }
                    .accessibilityIdentifier("tool." + id)
                    detail(item).padding(.horizontal, 6)
                }
            }
        case .section, .navigation, .archive, .notice, .skillCard: EmptyView()
        }
    }

    @ViewBuilder private func detail(_ item: ConsoleToolPage.Item) -> some View {
        if let detail = item.detail, !detail.isEmpty {
            Text(verbatim: detail).font(.footnote).foregroundStyle(.secondary)
        }
    }
}

struct ConsoleSearchField: View {
    let label: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField(label, text: $text, prompt: Text(verbatim: label).foregroundColor(.secondary))
                .accessibilityLabel(Text(verbatim: label))
                .textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.search)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        .frame(width: 44, height: 44).contentShape(Circle())
                }.buttonStyle(.plain).accessibilityLabel("Clear search")
            }
        }
        .padding(.leading, 16).padding(.trailing, 6).frame(minHeight: 46)
        .consoleGlass(in: Capsule())
    }
}

struct ConsoleToolField: View {
    let item: ConsoleToolPage.Item
    let grouped: Bool
    let endEditing: () -> Void
    let edit: (String) -> Void
    @State private var draft: String
    @FocusState private var focused: Bool

    init(item: ConsoleToolPage.Item, grouped: Bool = false, endEditing: @escaping () -> Void = {},
         edit: @escaping (String) -> Void) {
        self.item = item
        self.grouped = grouped
        self.endEditing = endEditing
        self.edit = edit
        _draft = State(initialValue: item.value ?? "")
    }

    var body: some View {
        let text = Binding(get: { draft }, set: {
            draft = $0
            edit($0)
        })
        VStack(alignment: .leading, spacing: 5) {
            if !grouped && item.input != "search" && item.id != "link" && !draft.isEmpty {
                Text(verbatim: item.title).font(.footnote).foregroundStyle(.secondary).padding(.top, 8)
            }
            Group {
                if grouped {
                    let multiline = item.input == "multiline"
                    let number = item.input == "number"
                    let layout = multiline ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                        : AnyLayout(HStackLayout(spacing: 8))
                    layout {
                        Text(verbatim: item.title).layoutPriority(1)
                        TextField(item.title, text: text, prompt: number ? nil : Text(verbatim: item.detail ?? "").foregroundColor(.secondary),
                                  axis: multiline ? .vertical : .horizontal)
                            .keyboardType(number ? .numberPad : .default)
                            .lineLimit(multiline ? 3...12 : 1...1)
                            .multilineTextAlignment(multiline ? .leading : .trailing)
                            .accessibilityLabel(Text(verbatim: item.title))
                        if number { Text(verbatim: item.detail ?? "") }
                    }
                    .consoleSettingRow()
                } else if item.input == "search" {
                    ConsoleSearchField(label: item.title, text: text)
                } else if item.id == "link" {
                    HStack(spacing: 12) {
                        Image(systemName: "link").foregroundStyle(.secondary).accessibilityHidden(true)
                        TextField(item.title, text: text, prompt: Text(verbatim: item.title).foregroundColor(.secondary))
                            .keyboardType(.URL).accessibilityLabel(Text(verbatim: item.title))
                    }
                    .frame(minHeight: 44)
                } else {
                    Group {
                        if item.input == "password" {
                            SecureField(item.title, text: text)
                        } else {
                            TextField(item.title, text: text,
                                      prompt: Text(verbatim: item.title).foregroundColor(.secondary),
                                      axis: item.input == "multiline" ? .vertical : .horizontal)
                                .lineLimit(item.input == "multiline" ? 4...12 : 1...1)
                                .keyboardType(item.input == "number" ? .numberPad : item.input == "url" ? .URL : .default)
                        }
                    }
                    .accessibilityLabel(Text(verbatim: item.title))
                    .consoleField()
                }
            }
            .autocorrectionDisabled().textInputAutocapitalization(.never)
            .focused($focused)
            .onSubmit { focused = false }
            .onChange(of: focused) { _, editing in
                if !editing && item.input == "url" { endEditing() }
            }
            .onChange(of: item.value) { previous, next in
                // A clear or rollback can arrive with the keyboard still up.
                // Protect only keystrokes newer than the acknowledged value.
                if !focused || draft == previous { draft = next ?? "" }
            }
            .onChange(of: item.hasValue) { _, hasValue in
                if hasValue == false { draft = "" }
            }
            if item.input == "password", item.hasValue == true, draft.isEmpty {
                Button("Discard unsaved value") { edit("") }
                    .buttonStyle(ConsoleActionStyle())
            }
        }
    }
}

private struct ConsoleShareLink: View {
    let item: ConsoleToolPage.Item
    let url: URL
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Link(url.absoluteString, destination: url)
                .font(.callout).textSelection(.enabled)
            HStack {
                Button {
                    UIPasteboard.general.string = url.absoluteString
                    copied = true
                } label: {
                    Label(copied ? item.copied ?? item.title : item.copy ?? item.title,
                          systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                Spacer()
                ShareLink(item: url)
            }.buttonStyle(ConsoleActionStyle())
        }
        .onChange(of: url) { _, _ in copied = false }
    }
}

private struct ConsoleImportFile: View {
    let item: ConsoleToolPage.Item
    let limit: Int
    let picked: (String) -> Void
    @State private var selecting = false
    @State private var reading = false
    @State private var failure: String?

    var body: some View {
        Button { selecting = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "doc.badge.plus").frame(width: 22)
                Text(verbatim: item.title).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if reading { ProgressView() }
                else { Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary) }
            }
            .consoleSettingRow()
        }
        .buttonStyle(.plain)
        .consoleGroup()
        .disabled(reading)
        .accessibilityIdentifier("tool.file")
        .fileImporter(isPresented: $selecting, allowedContentTypes: [.json]) { result in
            reading = true
            failure = nil
            Task { @MainActor in
                defer { reading = false }
                do {
                    let url = try result.get()
                    let data = try await Self.read(url, limit: limit)
                    guard data.count <= limit else { failure = item.tooLarge; return }
                    picked(String(decoding: data, as: UTF8.self))
                } catch { failure = error.localizedDescription }
            }
        }
        if let failure { Text(verbatim: failure).foregroundStyle(.red).font(.footnote).padding(.horizontal, 20) }
    }

    nonisolated private static func read(_ url: URL, limit: Int) async throws -> Data {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var data = Data()
        while data.count <= limit, let chunk = try handle.read(upToCount: limit + 1 - data.count), !chunk.isEmpty {
            data.append(chunk)
        }
        return data
    }
}

struct ConsoleRecovery: View {
    let content: ConsoleToolForm

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                controls
                    .multilineTextAlignment(.center).padding(.horizontal, 30).padding(.vertical, 80)
                    .frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }.scrollBounceBehavior(.basedOnSize)
        }
    }

    private var controls: some View {
        VStack(spacing: 20) {
            Image(systemName: "arrow.triangle.2.circlepath.circle")
                .font(.system(size: 44, weight: .light)).foregroundStyle(.secondary).accessibilityHidden(true)
            ForEach(Array(content.page.items.enumerated()), id: \.offset) { _, item in
                if let id = item.id, item.kind == .button {
                    Button(role: item.danger == true ? .destructive : nil) { content.perform(id) } label: {
                        Text(verbatim: item.title).frame(minWidth: 160, minHeight: 32)
                    }
                    .consoleButton(prominent: id == "retry" || id == "refresh")
                    .disabled(item.enabled == false).accessibilityIdentifier("recovery." + id)
                } else {
                    Text(verbatim: item.title).font(.title3.weight(.semibold))
                    if let detail = item.detail, !detail.isEmpty {
                        Text(verbatim: detail).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

struct ConsoleToolScreen: View {
    let content: ConsoleToolForm

    var body: some View {
        let header = content.page.items.first
        let schedule = content.domain == .schedules ? content.page.layout(for: .schedules) : nil
        return NavigationStack {
            Group {
                if let schedule, schedule.scheduleSource != nil {
                    ConsoleSchedules(content: content, layout: schedule)
                        .id(schedule.newSchedule != nil)
                } else {
                    content
                }
            }
                .navigationTitle(Text(verbatim: header?.title ?? ""))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        if let close = header?.close {
                            Button { content.perform(close.id) } label: {
                                if schedule?.scheduleSaves.isEmpty == false {
                                    Text(verbatim: close.label)
                                } else {
                                    Label { Text(verbatim: close.label) } icon: { Image(systemName: "xmark") }
                                }
                            }.disabled(close.disabled).accessibilityIdentifier("tool.close")
                        }
                    }
                    if let source = schedule?.scheduleSource {
                        ToolbarItem(placement: .principal) {
                            ScheduleTitle(title: header?.title ?? "", source: source, perform: content.perform)
                        }
                    }
                    if let access = content.page.githubAccess, !access.links.isEmpty {
                        ToolbarItem(placement: .topBarTrailing) {
                            Menu {
                                ForEach(Array(access.links.enumerated()), id: \.offset) { _, item in
                                    if let url = item.linkURL { Link(item.title, destination: url) }
                                }
                                if let refresh = content.page.refresh {
                                    Button { content.perform("refresh") } label: {
                                        Label(refresh.title, systemImage: "arrow.clockwise")
                                    }.disabled(refresh.enabled == false)
                                }
                            } label: { Label("More", systemImage: "ellipsis") }
                        }
                    } else if let refresh = content.page.refresh, let id = refresh.id {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button { content.perform(id) } label: {
                                Label { Text(verbatim: refresh.title) } icon: { Image(systemName: "arrow.clockwise") }
                            }
                            .disabled(refresh.enabled == false)
                            .accessibilityIdentifier("tool." + id)
                        }
                    }
                }
        }
    }
}
