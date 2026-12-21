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
        VStack(alignment: .leading, spacing: 5) {
            if let title = archive.summary.first {
                Label { Text(verbatim: title) } icon: {
                    Image(systemName: "archivebox").foregroundStyle(.tint)
                }
                .font(.headline).accessibilityAddTraits(.isHeader)
            }
            ForEach(Array(archive.summary.dropFirst().enumerated()), id: \.offset) { _, text in
                Text(verbatim: text).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 6).padding(.top, 12)
        .accessibilityIdentifier("settings.archive")
        if let filter = archive.filter {
            ArchiveFilter(filter: filter, setValue: setFilter)
        }
        if let empty = archive.empty {
            Text(verbatim: empty).font(.subheadline).foregroundStyle(.secondary).padding(.horizontal, 6)
        }
        ForEach(archive.groups) { group in
            Text(verbatim: group.title).consoleHeading()
            ForEach(group.rows) { chat in chatRow(chat) }
        }
    }

    private func chatRow(_ chat: ConsoleSettings.Archive.Group.Chat) -> some View {
        let title = VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: chat.title).font(.body).lineLimit(2)
            if let badge = chat.badge {
                Text(verbatim: badge).font(.caption).foregroundStyle(.secondary)
                    .padding(.horizontal, 8).padding(.vertical, 2).background(.quaternary, in: Capsule())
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
                    Image(systemName: "ellipsis").font(.headline)
                        .frame(width: 36, height: 36).background(.quaternary, in: Circle())
                        .frame(width: 44, height: 44).contentShape(Circle())
                }
                .disabled(chat.actions.allSatisfy(\.disabled))
                .accessibilityLabel(Text("Actions for \(chat.title)"))
            }
        }
        .buttonStyle(.plain)
        .consoleFormRow()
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
