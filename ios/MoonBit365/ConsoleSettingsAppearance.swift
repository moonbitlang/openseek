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
        ConsoleForm {
            ForEach(settings.groups, id: \.title) { group in
                Text(verbatim: group.title).consoleHeading()
                ForEach(group.rows) { row in
                    if row.id == "theme" {
                        theme(row)
                    } else {
                        ConsoleOptionMenu(title: row.label, detail: row.detail, options: row.options, select: select)
                            .accessibilityIdentifier("settings.appearance." + row.id)
                    }
                }
            }
        }
    }

    private func theme(_ row: ConsoleSettingsAppearance.Row) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: row.label).font(.headline)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { options(row, compact: true) }
                VStack(spacing: 10) { options(row, compact: false) }
            }
            Text(verbatim: row.detail).font(.footnote).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 6).padding(.bottom, 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("settings.appearance." + row.id)
    }

    private func options(_ row: ConsoleSettingsAppearance.Row, compact: Bool) -> some View {
        ForEach(row.options) { option in
            Button { select(option.id) } label: {
                let layout = compact ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 12))
                layout {
                    Image(systemName: symbol(option.id)).font(.title2)
                    Text(verbatim: option.label).font(.subheadline.weight(.medium))
                        .fixedSize(horizontal: compact, vertical: true)
                }
                .frame(maxWidth: .infinity, minHeight: compact ? 56 : 44)
            }
            .consoleButton(prominent: option.selected)
            .buttonBorderShape(.roundedRectangle(radius: 20))
            .accessibilityAddTraits(option.selected ? .isSelected : [])
        }
    }

    private func symbol(_ id: String) -> String {
        switch id {
        case "theme:light": "sun.max.fill"
        case "theme:dark": "moon.fill"
        default: "circle.lefthalf.filled"
        }
    }
}
