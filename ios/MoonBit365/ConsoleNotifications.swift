import SwiftUI

struct ConsoleContextMenu: Decodable {
    let token, title: String
    let copy: ConsoleSettings.Control
    let items: [ConsoleSettings.Control]
}

struct ConsoleNotifications: View {
    struct Panel: Decodable {
        let token: String
        let corner: String
        let items: [Item]
    }

    struct Item: Decodable, Identifiable {
        let id, message: String
        let dismiss, toggle: ConsoleSettings.Control?
        let details: String?
    }

    let panel: Panel
    let perform: (String) -> Void
    private let maxHeight: CGFloat = 220
    @State private var height: CGFloat = 64

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                ForEach(panel.items) { item in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .top, spacing: 10) {
                            if let dismiss = item.dismiss {
                                Button { perform(dismiss.id) } label: {
                                    HStack(alignment: .top) {
                                        Text(item.message)
                                            .multilineTextAlignment(.leading)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                                            .accessibilityLabel(dismiss.label)
                                    }
                                    .frame(minHeight: 44)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("notifications." + item.id)
                            } else {
                                ProgressView()
                                Text(item.message).frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        if let toggle = item.toggle {
                            Button { perform(toggle.id) } label: {
                                Text(toggle.label).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(toggle.disabled)
                        }
                        if let detail = item.details {
                            Text(detail).font(.footnote.monospaced()).textSelection(.enabled)
                        }
                    }
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .consoleGlass(in: RoundedRectangle(cornerRadius: 20))
                }
            }
            .consoleGlassGroup()
            .padding(.vertical, 6)
            .font(.subheadline)
            .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollClipDisabled(height <= maxHeight)
        .frame(height: min(height, maxHeight))
    }
}
