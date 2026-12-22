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
                        icon("refresh", symbol: "arrow.clockwise")
                            .disabled(!list.canRefresh)
                            .accessibilityLabel(Text(verbatim: list.refresh))
                            .accessibilityIdentifier("skills.refresh")
                    }
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .frame(height: 56)
            if let list = page.list {
                Picker(page.title, selection: Binding(get: { list.tabs.first { $0.selected }?.id ?? "" }, set: perform)) {
                    ForEach(list.tabs) { tab in
                        Text(verbatim: tab.title).tag(tab.id)
                    }
                }
                .pickerStyle(.segmented)
                .consoleGlass(in: Capsule())
                .frame(height: 48)
            }
            if let content {
                content.padding(.horizontal, -16)
            }
        }
        .padding(.horizontal, 16)
        .background {
            if content != nil { Color(uiColor: .systemBackground).ignoresSafeArea() }
            else if #unavailable(iOS 26.0) { Color(uiColor: .systemBackground) }
        }
    }

    private func icon(_ id: String, symbol: String) -> some View {
        Button { perform(id) } label: {
            Image(systemName: symbol).font(.body.weight(.medium))
                .frame(width: 44, height: 44).contentShape(Circle())
        }
        .buttonStyle(.plain).consoleGlass(in: Circle(), interactive: true)
    }
}
