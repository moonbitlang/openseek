import SwiftUI

struct ConsoleForm<Content: View>: View {
    var background: Color = Color(uiColor: .systemGroupedBackground)
    var spacing: CGFloat = 16
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: spacing) { content }
                .padding(16)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(background.ignoresSafeArea())
    }
}

extension View {
    func consoleGroup() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .consoleGlass(in: RoundedRectangle(cornerRadius: 28))
    }

    func consoleCard() -> some View {
        padding(16).consoleGroup()
    }

    func consoleSettingRow() -> some View {
        padding(.horizontal, 20).padding(.vertical, 11)
            .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
            .contentShape(Rectangle())
    }

    func consoleFootnote() -> some View {
        font(.footnote).foregroundStyle(.secondary)
            .padding(.horizontal, 20).fixedSize(horizontal: false, vertical: true)
    }

    func consoleFormRow() -> some View {
        frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
    }

    func consoleField() -> some View {
        padding(.horizontal, 16).padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
            .consoleGlass(in: RoundedRectangle(cornerRadius: 23))
    }
}

/// Rows share a single surface, including the menu's entire tap target.
struct ConsoleRows<Item, Row: View>: View {
    let items: [Item]
    var inset: CGFloat = 20
    @ViewBuilder let row: (Item) -> Row

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                if index > 0 { Divider().padding(.leading, inset) }
                row(item)
            }
        }
        .consoleGroup()
    }
}

/// Primary actions on a surface use a solid capsule. Secondary actions are plain.
struct ConsoleActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    var primary = false

    func makeBody(configuration: Configuration) -> some View {
        let danger = configuration.role == .destructive
        // Keep the ends clear of wrapped labels at accessibility sizes.
        let minimumHeight: CGFloat = 40
        return configuration.label
            .font(.subheadline.weight(.medium))
            .foregroundStyle(danger ? Color.red : primary ? Color(uiColor: .systemBackground) : .primary)
            .padding(.horizontal, primary ? 16 : 4).padding(.vertical, 6)
            .frame(minWidth: 44, minHeight: minimumHeight)
            .background(primary ? Color(uiColor: .label) : .clear,
                        in: RoundedRectangle(cornerRadius: minimumHeight / 2, style: .circular))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .opacity(!enabled ? 0.35 : configuration.isPressed ? 0.6 : 1)
    }
}

struct ConsoleOptionMenu: View {
    let title: String
    let options: [ConsoleSettingsAppearance.Option]
    let select: (String) -> Void
    var expanded = false
    var isSetting = false
    var more: ConsoleToolPage.Item?
    private var selected: ConsoleSettingsAppearance.Option? { options.first(where: \.selected) }

    private var picker: some View {
        Picker(selection: Binding(get: { selected?.id },
                                  set: { if let id = $0 { select(id) } })) {
            ForEach(options) { option in
                Text(verbatim: option.label).tag(Optional(option.id))
            }
        } label: { Text(verbatim: title) }
    }

    var body: some View {
        Menu {
            picker.pickerStyle(.inline)
            if let more, let id = more.id {
                Button { select(id) } label: { Text(verbatim: more.title) }
                    .disabled(more.enabled == false)
                    .accessibilityIdentifier("tool." + id)
            }
        } label: {
            if isSetting {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        Text(verbatim: title).fixedSize()
                        Spacer(minLength: 0)
                        selection.fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: title)
                        selection
                    }
                }
                .multilineTextAlignment(.leading)
                .consoleSettingRow()
            } else {
                selection.padding(.horizontal, 4).frame(minHeight: 32)
            }
        }
        .consoleButton(prominent: false, onGlass: isSetting)
        .accessibilityLabel(Text(verbatim: title))
        .accessibilityValue(Text(verbatim: selected?.label ?? ""))
    }

    private var selection: some View {
        HStack(spacing: 8) {
            Text(verbatim: selected?.label ?? title)
                .lineLimit(isSetting ? nil : 2).truncationMode(.middle)
            if expanded { Spacer(minLength: 0) }
            Image(systemName: expanded ? "chevron.down" : "chevron.up.chevron.down")
                .font(.caption.weight(.semibold)).accessibilityHidden(true)
        }
        .foregroundStyle(isSetting ? Color(uiColor: .secondaryLabel) : .primary)
    }
}
