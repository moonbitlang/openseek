import SwiftUI

extension ConsoleSettings {
    struct Archive: Decodable {
        struct Filter: Decodable, Identifiable {
            let id, label, value: String
        }
        struct Group: Decodable, Identifiable {
            struct Chat: Decodable, Identifiable {
                let id, title: String
                let badge: String?
                let open: Control?
                let actions: [Control]
            }
            let id, title: String
            let rows: [Chat]
        }
        struct Confirmation: Decodable {
            let title, message: String
            let cancel, confirm: Control
        }
        let summary: [String]
        let filter: Filter?
        let groups: [Group]
        let empty: String?
        let confirmation: Confirmation?
    }
}

struct ConsoleArchiveSettings: View {
    let archive: ConsoleSettings.Archive
    let perform: (String) -> Void
    let setFilter: (String, String) -> Void

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(archive.summary.enumerated()), id: \.offset) { index, text in
                        Text(verbatim: text)
                            .font(index == 0 ? .headline : .subheadline)
                            .foregroundStyle(index == 0 ? Color.primary : .secondary)
                    }
                }
                if let filter = archive.filter {
                    ArchiveFilter(filter: filter, setValue: setFilter)
                }
                if let empty = archive.empty {
                    Text(verbatim: empty)
                        .font(.subheadline).foregroundStyle(.secondary)
                        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                        .consoleGlass(in: RoundedRectangle(cornerRadius: 20))
                }
                ForEach(archive.groups) { group in
                    Section {
                        ForEach(group.rows) { chat in
                            chatRow(chat)
                        }
                    } header: {
                        Text(verbatim: group.title).font(.headline).accessibilityAddTraits(.isHeader)
                            .padding(.top, 6)
                    }
                }
            }
            .padding(16)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color(uiColor: .systemGroupedBackground))
        .accessibilityIdentifier("settings.archive")
        .alert(Text(verbatim: archive.confirmation?.title ?? ""),
               isPresented: Binding(get: { archive.confirmation != nil }, set: { _ in }),
               presenting: archive.confirmation) { dialog in
            Button(role: .cancel) { perform(dialog.cancel.id) } label: { Text(verbatim: dialog.cancel.label) }
            Button(role: .destructive) { perform(dialog.confirm.id) } label: { Text(verbatim: dialog.confirm.label) }
                .disabled(dialog.confirm.disabled)
        } message: { dialog in
            Text(verbatim: dialog.message)
        }
    }

    private func chatRow(_ chat: ConsoleSettings.Archive.Group.Chat) -> some View {
        let title = VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: chat.title).font(.body).lineLimit(2)
            if let badge = chat.badge {
                Text(verbatim: badge).font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())

        return HStack(spacing: 8) {
            if let open = chat.open {
                Button { perform(open.id) } label: { title }
                    .buttonStyle(.plain).disabled(open.disabled)
            } else {
                title
            }
            if !chat.actions.isEmpty {
                Menu {
                    ForEach(chat.actions) { action in
                        Button(role: action.danger ? .destructive : nil) { perform(action.id) } label: {
                            Label { Text(verbatim: action.label) } icon: {
                                Image(systemName: action.danger ? "trash" : "arrow.uturn.backward")
                            }
                        }.disabled(action.disabled)
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.title3)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .disabled(chat.actions.allSatisfy(\.disabled))
                .accessibilityLabel(Text("Actions for \(chat.title)"))
            }
        }
        .padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 6)
        .consoleGlass(in: RoundedRectangle(cornerRadius: 20))
    }
}

private struct ArchiveFilter: View {
    let filter: ConsoleSettings.Archive.Filter
    let setValue: (String, String) -> Void
    // Keep the editing buffer and insertion point while search results arrive.
    @State private var query: String

    init(filter: ConsoleSettings.Archive.Filter, setValue: @escaping (String, String) -> Void) {
        self.filter = filter
        self.setValue = setValue
        _query = State(initialValue: filter.value)
    }

    private func edit(_ value: String) {
        query = value
        setValue(filter.id, value)
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField(filter.label, text: Binding(get: { query }, set: edit))
                .textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.search)
                .accessibilityIdentifier("settings.archive.filter")
            if !query.isEmpty {
                Button { edit("") } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        .frame(minWidth: 44, minHeight: 44)
                }.buttonStyle(.plain).accessibilityLabel("Clear search")
            }
        }
        .padding(.leading, 16).padding(.trailing, 6).frame(minHeight: 46)
        .consoleGlass(in: Capsule())
    }
}
