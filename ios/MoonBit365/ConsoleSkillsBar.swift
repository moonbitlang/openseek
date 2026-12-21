import SwiftUI

struct ConsoleSkillsBar: View {
    struct Page: Decodable {
        struct Tab: Decodable, Identifiable {
            let id, label: String
            let count: Int?
            let selected: Bool
            var title: String { count.map { "\(label) \($0)" } ?? label }
        }
        struct ListToolbar: Decodable {
            let tabs: [Tab]
            let refresh: String
            let canRefresh: Bool
        }
        let token, title, dismiss: String
        let list: ListToolbar?
        var height: CGFloat { list == nil ? 56 : 104 }
    }

    let page: Page
    let content: ConsoleToolForm?
    let perform: (String) -> Void

    var body: some View {
        if let content {
            content.consoleBar(edge: .top) { header }
        } else {
            header.consoleGlassGroup()
                .background {
                    if #unavailable(iOS 26.0) { Color(uiColor: .systemBackground) }
                }
        }
    }

    private var header: some View {
        VStack(spacing: 0) {
            ZStack {
                Text(verbatim: page.title).font(.headline).lineLimit(1)
                    .padding(.horizontal, 60).accessibilityAddTraits(.isHeader)
                HStack {
                    let detail = page.list == nil
                    icon(detail ? "back" : "close", symbol: detail ? "chevron.backward" : "xmark")
                        .accessibilityLabel(detail ? Text("Back") : Text(verbatim: page.dismiss))
                        .accessibilityIdentifier("skills.close")
                    Spacer()
                    if let list = page.list {
                        icon("refresh", symbol: "arrow.clockwise", enabled: list.canRefresh)
                            .accessibilityLabel(Text(verbatim: list.refresh))
                            .accessibilityIdentifier("skills.refresh")
                    }
                }
            }
            .frame(height: 56)
            if let list = page.list {
                HStack(spacing: 10) {
                    ForEach(list.tabs) { tab in
                        Button { if !tab.selected { perform(tab.id) } } label: {
                            Text(verbatim: tab.title).font(.subheadline.weight(.medium))
                                .lineLimit(1).minimumScaleFactor(0.75)
                                .frame(maxWidth: .infinity, minHeight: 28)
                        }
                        .consoleButton(prominent: tab.selected)
                        .accessibilityAddTraits(tab.selected ? .isSelected : [])
                    }
                }
                .frame(height: 48)
            }
        }
        .padding(.horizontal, 16)
    }

    private func icon(_ id: String, symbol: String, enabled: Bool = true) -> some View {
        Button { perform(id) } label: {
            Image(systemName: symbol).font(.body.weight(.medium))
                .frame(width: 44, height: 44).contentShape(Circle())
        }
        .buttonStyle(.plain).consoleGlass(in: Circle(), interactive: enabled)
        .disabled(!enabled)
    }
}
