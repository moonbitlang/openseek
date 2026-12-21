import SwiftUI

/// A shared canvas for tool and settings pages. Keep long repository and
/// archive lists lazy, and let individual controls own their glass.
struct ConsoleForm<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                content
            }
            .padding(16)
        }
        .consoleGlassGroup()
        .scrollDismissesKeyboard(.interactively)
        .background {
            LinearGradient(colors: [Color.accentColor.opacity(0.09), .clear],
                           startPoint: .topLeading, endPoint: .center)
                .background(Color(uiColor: .systemGroupedBackground))
                .ignoresSafeArea()
        }
    }
}

extension View {
    func consoleHeading() -> some View {
        font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            .padding(.horizontal, 6).padding(.top, 8)
            .accessibilityAddTraits(.isHeader)
    }

    func consoleFormRow(interactive: Bool = false) -> some View {
        padding(.horizontal, 16).padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
            .contentShape(RoundedRectangle(cornerRadius: 22))
            .consoleGlass(in: RoundedRectangle(cornerRadius: 22), interactive: interactive)
    }
}

struct ConsoleOptionMenu: View {
    let title: String
    let detail: String?
    let options: [ConsoleSettingsAppearance.Option]
    let select: (String) -> Void
    @Environment(\.isEnabled) private var enabled
    private var selected: ConsoleSettingsAppearance.Option? { options.first(where: \.selected) }

    private var value: some View {
        HStack(spacing: 6) {
            if let selected {
                Text(verbatim: selected.label)
            }
            Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold))
        }
        .foregroundStyle(.tint)
    }

    var body: some View {
        Menu {
            Picker(selection: Binding(get: { selected?.id },
                                      set: { if let id = $0 { select(id) } })) {
                ForEach(options) { option in
                    Text(verbatim: option.label).tag(Optional(option.id))
                }
            } label: { Text(verbatim: title) }
            .pickerStyle(.inline)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                ViewThatFits(in: .horizontal) {
                    HStack {
                        Text(verbatim: title).fixedSize()
                        Spacer(minLength: 12)
                        value.fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 6) { Text(verbatim: title); value }
                }
                if let detail, !detail.isEmpty {
                    Text(verbatim: detail).font(.footnote).foregroundStyle(.secondary)
                }
            }
            .multilineTextAlignment(.leading)
            .consoleFormRow(interactive: enabled)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: title))
        .accessibilityValue(Text(verbatim: selected?.label ?? ""))
        .accessibilityHint(Text(verbatim: detail ?? ""))
    }
}
