import SwiftUI

extension ConsoleSettings {
    struct Archive: Decodable {
        struct Filter: Decodable, Identifiable {
            let id, label, value: String
        }
        struct Group: Decodable, Identifiable {
            struct Chat: Decodable, Identifiable {
                let id, title: String
                let worktree: String?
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

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if archive.filter == nil, let empty = archive.empty {
                HStack(spacing: 12) {
                    Text(verbatim: archive.summary.first ?? empty)
                    Spacer(minLength: 0)
                    Text("None").foregroundStyle(.secondary)
                }
                .consoleSettingRow()
                .consoleGroup()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: empty))
            } else {
                archiveList
            }
        }
        .accessibilityIdentifier("settings.archive")
    }

    private var archiveList: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title = archive.summary.first {
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                    : AnyLayout(HStackLayout(spacing: 8))
                layout {
                    Text(verbatim: title).font(.headline).accessibilityAddTraits(.isHeader)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let count = archive.summary.dropFirst().first {
                        Text(verbatim: count).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 4)
            }
            if let filter = archive.filter {
                ArchiveFilter(filter: filter, setValue: setFilter)
            }
            if let empty = archive.empty {
                Text(verbatim: empty)
                    .font(.subheadline).foregroundStyle(.secondary)
                    .padding(.horizontal, 20)
            }
            ForEach(archive.groups) { group in
                if archive.groups.count > 1 {
                    Text(verbatim: group.title).consoleFootnote().accessibilityAddTraits(.isHeader)
                }
                ConsoleRows(items: group.rows) { chat in
                    chatRow(chat)
                }
            }
            if archive.empty == nil {
                ForEach(Array(archive.summary.dropFirst(2).enumerated()), id: \.offset) { _, note in
                    Text(verbatim: note).consoleFootnote()
                }
            }
        }
    }

    private func chatRow(_ chat: ConsoleSettings.Archive.Group.Chat) -> some View {
        let title = VStack(alignment: .leading, spacing: 3) {
            ConversationTitle(title: chat.title, worktree: chat.worktree, lines: 2).font(.body)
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
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .disabled(chat.actions.allSatisfy(\.disabled))
                .accessibilityLabel(Text("Actions for \(chat.title)"))
            }
        }
        .padding(.leading, 20).padding(.trailing, 8).padding(.vertical, 6)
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
        ConsoleSearchField(label: filter.label, text: Binding(get: { query }, set: edit))
            .accessibilityIdentifier("settings.archive.filter")
    }
}
