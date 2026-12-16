import SwiftUI

struct ConsoleSettingsAppearance: Decodable {
    struct Group: Decodable {
        let title: String
        let rows: [Row]
    }

    struct Row: Decodable, Identifiable {
        let id, label, detail: String
        let options: [Option]
    }

    struct Option: Decodable, Identifiable {
        let id, label: String
        let selected: Bool
    }

    let token: String
    let groups: [Group]
}

struct ConsoleAppearanceForm: View {
    let settings: ConsoleSettingsAppearance
    let select: (String) -> Void

    var body: some View {
        Form {
            ForEach(settings.groups, id: \.title) { group in
                Section {
                    ForEach(group.rows) { row in
                        VStack(alignment: .leading, spacing: 6) {
                            Picker(selection: Binding(
                                get: { row.options.first(where: \.selected)?.id },
                                set: { if let id = $0 { select(id) } }
                            )) {
                                ForEach(row.options) { option in
                                    Text(verbatim: option.label).tag(Optional(option.id))
                                }
                            } label: {
                                Text(verbatim: row.label)
                            }
                            .pickerStyle(.menu)
                            .accessibilityIdentifier("settings.appearance." + row.id)
                            Text(verbatim: row.detail).font(.footnote).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    }
                } header: {
                    Text(verbatim: group.title)
                }
            }
        }
    }
}
