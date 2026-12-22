import SwiftUI

extension ConsoleToolPage {
    struct GitHubAccess {
        let connect: Item?
        let refresh: Item
        let progress: [Item]
        let errors: [Item]
        let links: [Item]
    }

    var githubAccess: GitHubAccess? {
        guard let refresh = items.first(where: { $0.id == "connectors:refresh" }) else { return nil }
        // The shared import form exposes the GitHub server only. Keep the
        // original opaque action and separate the provider link from management.
        let connect = items.first { $0.id?.hasPrefix("connectors:connect:") == true }
        let progress = items.filter { item in
            guard let id = item.id else { return false }
            return id.hasPrefix("authorization:") ||
                ["connectors:code", "connectors:authorize", "connectors:cancel"].contains(id)
        }
        let errors = items.filter { $0.error == true }
        let links = items.filter { $0.kind == .link && $0.id != "connectors:authorize" }
        return GitHubAccess(connect: connect, refresh: refresh, progress: progress, errors: errors, links: links)
    }
}

struct ConsoleGitHubAccess: View {
    let access: ConsoleToolPage.GitHubAccess
    let perform: (String) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ConsoleForm {
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                : AnyLayout(HStackLayout(spacing: 12))
            layout {
                Label("GitHub", systemImage: "arrow.triangle.branch")
                    .font(.headline).frame(maxWidth: .infinity, alignment: .leading)
                if let action = access.connect, let id = action.id, access.progress.isEmpty {
                    Button("Authorize") { perform(id) }
                        .accessibilityHint(Text(verbatim: action.title))
                        .buttonStyle(ConsoleActionStyle(primary: true))
                        .disabled(action.enabled == false)
                        .accessibilityIdentifier("tool." + id)
                } else if access.progress.isEmpty && access.refresh.enabled == true {
                    Button("Retry") { perform("connectors:refresh") }
                        .buttonStyle(ConsoleActionStyle(primary: true))
                } else {
                    ProgressView()
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
            .consoleGroup()

            if access.connect == nil && access.refresh.enabled == true && access.errors.isEmpty {
                Text("GitHub authorization is unavailable.").consoleFootnote()
            }
            ForEach(Array(access.errors.enumerated()), id: \.offset) { _, item in
                Text(verbatim: item.title).foregroundStyle(.red).font(.footnote)
                    .textSelection(.enabled).padding(.horizontal, 20)
            }
            if !access.progress.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(access.progress.enumerated()), id: \.offset) { _, item in
                        if item.kind == .text {
                            if item.id != "connectors:code" {
                                Text(verbatim: item.title).font(.headline)
                                if let detail = item.detail, !detail.isEmpty {
                                    Text(verbatim: detail).font(.subheadline).foregroundStyle(.secondary)
                                }
                            } else {
                                Text(verbatim: item.title).font(.title2.monospaced()).textSelection(.enabled)
                            }
                        } else if let url = item.linkURL {
                            Link(destination: url) { Label(item.title, systemImage: "arrow.up.right") }
                                .frame(minHeight: 44)
                        } else if let id = item.id, item.kind == .button {
                            Button { perform(id) } label: { Text(verbatim: item.title) }
                                .buttonStyle(ConsoleActionStyle())
                                .disabled(item.enabled == false)
                                .accessibilityIdentifier("tool." + id)
                        }
                    }
                }
                .padding(.horizontal, 20)
            }
        }
    }
}
