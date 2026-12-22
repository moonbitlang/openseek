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
        ConsoleForm(spacing: 32) {
            ForEach(settings.groups, id: \.title) { group in
                ConsoleRows(items: group.rows) { row in
                    ConsoleOptionMenu(title: row.label, options: row.options, select: select, isSetting: true)
                        .accessibilityHint(Text(verbatim: row.detail))
                        .accessibilityIdentifier("settings.appearance." + row.id)
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(Text(verbatim: group.title))
            }
        }
    }
}
