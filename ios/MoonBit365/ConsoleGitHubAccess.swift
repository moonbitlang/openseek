import SwiftUI

extension ConsoleToolPage {
    struct GitHubAccess {
        struct Authorization {
            let row: ConsoleSettings.Row
            let url: URL?
        }

        let connect: Item?
        let refresh: Item
        let authorization: Authorization?
        let errors: [Item]
        let links: [Item]
    }

    var githubAccess: GitHubAccess? {
        guard let refresh = items.first(where: { $0.id == "connectors:refresh" }) else { return nil }
        let connect = items.first { $0.id?.hasPrefix("connectors:connect:") == true }
        let errors = items.filter { $0.error == true }
        let links = items.filter { $0.kind == .link && $0.id != "connectors:authorize" }
        return GitHubAccess(connect: connect, refresh: refresh, authorization: githubAuthorization,
                            errors: errors, links: links)
    }

    // Import flattens the GitHub connector's rows and supplies a direct
    // provider URL. Reassemble the pending row for the same UI as Settings.
    private var githubAuthorization: GitHubAccess.Authorization? {
        guard let heading = items.first(where: { $0.id?.hasPrefix("authorization:") == true }),
              let id = heading.id else { return nil }
        var statuses: [ConsoleSettings.Row.Status] = []
        var controls: [ConsoleSettings.Control] = []
        var url: URL?
        for item in items {
            guard let id = item.id else { continue }
            switch (item.kind, id) {
            case (.text, "connectors:code"):
                statuses.append(.init(text: item.title, kind: .code))
            case (.link, "connectors:authorize"):
                guard let destination = item.linkURL else { continue }
                url = destination
                controls.append(.init(id: id, label: item.title, kind: .link, enabled: item.enabled != false))
            case (.button, "connectors:cancel"):
                controls.append(.init(id: id, label: item.title, kind: .button, enabled: item.enabled != false))
            default: continue
            }
        }
        let row = ConsoleSettings.Row(id: id, title: heading.title, detail: heading.detail, values: nil,
                                      statuses: statuses, controls: controls)
        return .init(row: row, url: url)
    }
}

struct ConsoleGitHubAccess: View {
    let access: ConsoleToolPage.GitHubAccess
    let perform: (String) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ConsoleForm {
            VStack(spacing: 0) {
                header
                if let authorization = access.authorization {
                    Divider().padding(.leading, 20)
                    ConsoleSettingsRow(row: authorization.row, linkDestination: authorization.url, performControl: perform)
                }
            }
            .consoleGroup()

            if access.connect == nil && access.refresh.enabled == true && access.errors.isEmpty {
                Text("GitHub authorization is unavailable.").consoleFootnote()
            }
            ForEach(Array(access.errors.enumerated()), id: \.offset) { _, item in
                Text(verbatim: item.title).foregroundStyle(.red).font(.footnote)
                    .textSelection(.enabled).padding(.horizontal, 20)
            }
        }
    }

    private var header: some View {
        let layout = typeSize.isAccessibilitySize && access.authorization == nil
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            Label("GitHub", systemImage: "arrow.triangle.branch")
                .font(.headline).frame(maxWidth: .infinity, alignment: .leading)
            if let action = access.connect, let id = action.id, access.authorization == nil {
                Button("Authorize") { perform(id) }
                    .accessibilityHint(Text(verbatim: action.title))
                    .buttonStyle(ConsoleActionStyle(primary: true))
                    .disabled(action.enabled == false)
                    .accessibilityIdentifier("tool." + id)
            } else if access.authorization == nil && access.refresh.enabled == true {
                Button("Retry") { perform("connectors:refresh") }
                    .buttonStyle(ConsoleActionStyle(primary: true))
            } else {
                ProgressView()
            }
        }
        .consoleSettingRow()
    }
}
