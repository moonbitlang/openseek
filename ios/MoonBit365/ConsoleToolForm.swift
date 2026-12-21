import SwiftUI
import UniformTypeIdentifiers

struct ConsoleToolPage: Decodable {
    struct Item: Decodable {
        enum Kind: String, Decodable {
            case navigation, section, text, notice, button, toggle, field, picker, archive, document, link, file, share
        }
        let kind: Kind
        let title: String
        let id, detail, input, value, copy, url: String?
        let enabled, danger, error, on, hasValue: Bool?
        let options: [ConsoleSettingsAppearance.Option]?
        let close: ConsoleSettings.Control?
        let maxBytes: Int?
        let tooLarge, copied: String?
        let archive: ConsoleSettings.Archive?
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

    var groups: [Group] {
        let refreshID = refresh?.id
        var groups: [Group] = []
        for item in items {
            switch item.kind {
            case .navigation, .archive, .notice: continue
            case .button where item.id == refreshID: continue
            case .section: groups.append(Group(title: item.title))
            default:
                if groups.isEmpty { groups.append(Group()) }
                groups[groups.count - 1].rows.append(item)
            }
        }
        return groups
    }
}

struct ConsoleToolForm: View {
    let page: ConsoleToolPage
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
        let confirmation = page.items.last?.archive?.confirmation
        ConsoleForm {
            ForEach(Array(page.groups.enumerated()), id: \.offset) { _, group in
                if let preview = group.rows.first, let id = preview.id, id.hasPrefix("preview:") {
                    skillCard(group, preview: preview, id: id)
                } else {
                    if let title = group.title { Text(verbatim: title).consoleHeading() }
                    ForEach(Array(group.rows.enumerated()), id: \.offset) { _, item in
                        row(item)
                            .id(item.id)
                            .disabled(item.enabled == false)
                    }
                }
            }
            if let archive = page.items.last?.archive {
                ConsoleArchiveSettings(archive: archive, perform: perform, setFilter: edit)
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

    private func skillCard(_ group: ConsoleToolPage.Group, preview: ConsoleToolPage.Item, id: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Button { submit(id) } label: {
                HStack(spacing: 12) {
                    Image(systemName: "puzzlepiece.extension.fill").font(.title2).foregroundStyle(.tint)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: preview.title).font(.headline)
                        if let source = group.title {
                            Text(verbatim: source).font(.caption).foregroundStyle(.secondary)
                        }
                        detail(preview)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.forward").font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain).multilineTextAlignment(.leading)
            .disabled(preview.enabled == false).accessibilityIdentifier("tool." + id)
            Divider()
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { skillActions(group) }
                VStack(alignment: .leading, spacing: 10) { skillActions(group) }
            }
        }
        .consoleFormRow()
    }

    private func skillActions(_ group: ConsoleToolPage.Group) -> some View {
        ForEach(Array(group.rows.dropFirst().enumerated()), id: \.offset) { _, item in
            Group {
                if let id = item.id, item.kind == .button {
                    action(item, id: id, onGlass: true)
                } else if let id = item.id, item.kind == .toggle {
                    toggle(item, id: id)
                } else {
                    Text(verbatim: item.title).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .disabled(item.enabled == false)
        }
    }

    private func toggle(_ item: ConsoleToolPage.Item, id: String) -> some View {
        Toggle(isOn: Binding(get: { item.on == true }, set: { _ in submit(id) })) {
            Text(verbatim: item.title)
        }
        .frame(minHeight: 44)
        .accessibilityIdentifier("tool." + id)
    }

    private func action(_ item: ConsoleToolPage.Item, id: String, onGlass: Bool = false) -> some View {
        let primary = ["confirm", "import", "done", "save", "saveModel", "saveKey"].contains(id)
            || id.hasPrefix("install:") || id.hasPrefix("update:")
        return Button(role: item.danger == true ? .destructive : nil) { submit(id) } label: {
            Text(verbatim: item.title).fixedSize(horizontal: false, vertical: true)
                .foregroundColor(item.danger == true ? .red : nil)
                .frame(maxWidth: onGlass ? nil : .infinity)
        }
        .consoleButton(prominent: primary && item.danger != true, onGlass: onGlass)
        .controlSize(.large)
        .accessibilityIdentifier("tool." + id)
    }

    @ViewBuilder private func row(_ item: ConsoleToolPage.Item) -> some View {
        let title = Text(verbatim: item.title)
        switch item.kind {
        case .text:
            VStack(alignment: .leading, spacing: 4) {
                title
                detail(item)
            }
            .foregroundStyle(item.error == true ? Color.red : Color.primary)
            .textSelection(.enabled)
            .padding(.horizontal, 6).padding(.vertical, 4)
        case .link:
            if let href = item.url, let url = URL(string: href), url.host != nil,
               ["https", "http"].contains(url.scheme?.lowercased()) {
                Link(destination: url) { Label { title } icon: { Image(systemName: "arrow.up.right") } }
                    .consoleButton(prominent: false).controlSize(.large)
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
                        }.labelStyle(.iconOnly).consoleButton(prominent: false).buttonBorderShape(.circle)
                            .controlSize(.large)
                    }
                }
                ConsoleSkillDocument(markdown: item.detail ?? "")
            }
            .padding(16)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22))
        case .button:
            if let id = item.id {
                if id.hasPrefix("select:") || id.hasPrefix("open:") {
                    Button { submit(id) } label: {
                        HStack(spacing: 12) {
                            if id.hasPrefix("select:") {
                                Image(systemName: "arrow.triangle.branch").foregroundStyle(.tint)
                            }
                            title.multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.forward").font(.footnote).foregroundStyle(.secondary)
                        }
                        .consoleFormRow(interactive: item.enabled != false)
                    }
                    .buttonStyle(.plain)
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
                .consoleFormRow()
            }
        case .picker:
            if let id = item.id {
                ConsoleOptionMenu(title: item.title, detail: item.detail, options: item.options ?? [], select: submit)
                    .accessibilityIdentifier("tool." + id)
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
        case .section, .navigation, .archive, .notice: EmptyView()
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
        .padding(.leading, 16).padding(.trailing, text.isEmpty ? 16 : 4).frame(minHeight: 46)
        .consoleGlass(in: Capsule())
    }
}

private struct ConsoleToolField: View {
    let item: ConsoleToolPage.Item
    let endEditing: () -> Void
    let edit: (String) -> Void
    @State private var draft: String
    @FocusState private var focused: Bool

    init(item: ConsoleToolPage.Item, endEditing: @escaping () -> Void, edit: @escaping (String) -> Void) {
        self.item = item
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
            if item.input != "search" { Text(verbatim: item.title).font(.subheadline.weight(.medium)).padding(.leading, 6) }
            Group {
                if item.input == "search" {
                    ConsoleSearchField(label: item.title, text: text)
                } else {
                    Group {
                        if item.input == "password" {
                            SecureField(item.title, text: text)
                        } else {
                            TextField(item.title, text: text, axis: item.input == "multiline" ? .vertical : .horizontal)
                                .lineLimit(item.input == "multiline" ? 4...12 : 1...1)
                                .keyboardType(item.input == "number" ? .numberPad : item.input == "url" ? .URL : .default)
                        }
                    }
                    .accessibilityLabel(Text(verbatim: item.title))
                    .consoleFormRow()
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
                    .consoleButton(prominent: false).controlSize(.large)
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
            }.consoleButton(prominent: false).controlSize(.large)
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
            Label { Text(verbatim: item.title) } icon: { Image(systemName: "doc.badge.plus") }
                .frame(maxWidth: .infinity)
        }
        .consoleButton(prominent: false)
        .controlSize(.large)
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
        if let failure { Text(verbatim: failure).foregroundStyle(.red) }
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
        NavigationStack {
            content
                .navigationTitle(Text(verbatim: header?.title ?? ""))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        if let close = header?.close {
                            Button { content.perform(close.id) } label: {
                                Label { Text(verbatim: close.label) } icon: { Image(systemName: "xmark") }
                            }.disabled(close.disabled).accessibilityIdentifier("tool.close")
                        }
                    }
                    if let refresh = content.page.refresh, let id = refresh.id {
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
