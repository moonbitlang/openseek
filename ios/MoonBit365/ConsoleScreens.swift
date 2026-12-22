import SwiftUI

struct WelcomeScreen: View {
    let signIn: (SignInMethod) -> Void

    var body: some View {
        GeometryReader { bounds in
            ScrollView {
                VStack(spacing: 36) {
                    VStack(spacing: 16) {
                        Image("WelcomeMark")
                            .resizable().frame(width: 64, height: 64)
                            .clipShape(RoundedRectangle(cornerRadius: 15))
                            .accessibilityHidden(true)
                        Text("Welcome to MoonBit 365")
                            .font(.largeTitle.bold()).multilineTextAlignment(.center)
                            .accessibilityAddTraits(.isHeader)
                    }
                    VStack(spacing: 12) {
                        Button { signIn(.email) } label: {
                            Text("Continue with email").frame(maxWidth: .infinity, minHeight: 36)
                        }
                        .consoleButton(prominent: true).accessibilityIdentifier("welcome.email")
                        Button { signIn(.github) } label: {
                            Text("Continue with GitHub").frame(maxWidth: .infinity, minHeight: 36)
                        }
                        .consoleButton(prominent: false).accessibilityIdentifier("welcome.github")
                    }
                    .controlSize(.large).font(.headline)
                }
                .frame(maxWidth: 400).padding(24)
                .frame(maxWidth: .infinity, minHeight: bounds.size.height)
            }
        }
        .background(Color(uiColor: .systemBackground))
    }
}

struct ConsoleCloudChat: Decodable, Identifiable {
    struct ID: Decodable, Hashable {
        let account, session: String
    }
    struct Labels: Decodable {
        let pin, unpin, rename, archive, delete, cancel, save, deleteTitle, deleteBody, archived, undo: String
    }
    enum Action {
        case open, pin, unpin, rename(String), archive, delete, undo

        var name: String {
            switch self {
            case .open: "open"
            case .pin: "pin"
            case .unpin: "unpin"
            case .rename: "rename"
            case .archive: "archive"
            case .delete: "delete"
            case .undo: "undo"
            }
        }
    }
    let id: ID
    let title: String
    let current: Bool
    let repository: String?
    let branch: String?

    let pinned: Bool?
    let editable: Bool?
    let removable: Bool?
}

struct ConsoleCatalog: Decodable {
    enum Action: Equatable {
        case newCloud, newCloudIn(String), importCloud, retry, tool(String)

        var id: String {
            switch self {
            case .newCloud, .newCloudIn: "newCloud"
            case .importCloud: "importCloud"
            case .retry: "retry"
            case let .tool(id): id
            }
        }

        init(id: String) {
            switch id {
            case "newCloud": self = .newCloud
            case "importCloud": self = .importCloud
            case "retry": self = .retry
            default: self = .tool(id)
            }
        }
    }
    struct Identity: Decodable {
        let login: String
        let avatar: URL?
    }
    struct Tool: Decodable, Identifiable {
        let id, title: String
        var symbol: String {
            switch id {
            case "importCloud": "square.and.arrow.down"
            case "importGithub": "arrow.triangle.branch"
            case "skills": "puzzlepiece.extension"
            case "scheduled": "calendar.badge.clock"
            default: "square.grid.2x2"
            }
        }
    }
    let notice: String?
    let account: String
    let identity: Identity
    let actions: [Tool]
    let scope: String

    func action(_ id: String) -> Tool? { actions.first { $0.id == id } }
}

final class NavigationModel: ObservableObject {
    @Published var catalog: ConsoleCatalog
    @Published var cloudChats: [ConsoleCloudChat]
    @Published var historyLabels: ConsoleCloudChat.Labels?
    var editCloudChat: @MainActor (ConsoleCloudChat.ID, ConsoleCloudChat.Action) -> Void = { _, _ in }
    @Published var workspaces: ConsoleWorkspaces
    let workspaceAction: @MainActor (ConsoleWorkspaces.Action) -> Void
    let openCloudChat: @MainActor (ConsoleCloudChat.ID) -> Void
    let refreshDevices: @MainActor (String) async -> Void
    init(_ catalog: ConsoleCatalog, cloudChats: [ConsoleCloudChat], workspaces: ConsoleWorkspaces,
         workspaceAction: @escaping @MainActor (ConsoleWorkspaces.Action) -> Void,
         openCloudChat: @escaping @MainActor (ConsoleCloudChat.ID) -> Void,
         refreshDevices: @escaping @MainActor (String) async -> Void) {
        self.catalog = catalog
        self.workspaces = workspaces
        self.workspaceAction = workspaceAction
        self.cloudChats = cloudChats
        self.openCloudChat = openCloudChat
        self.refreshDevices = refreshDevices
    }
}

private struct CloudChatRow: View {
    let chat: ConsoleCloudChat
    let model: NavigationModel
    let labels: ConsoleCloudChat.Labels?
    let indented: Bool
    @State private var renaming = false
    @State private var deleting = false
    @State private var title = ""

    var body: some View {
        let pinned = chat.pinned == true
        let row = Button { model.openCloudChat(chat.id) } label: {
            Text(verbatim: chat.title)
                .font(.body.weight(chat.current ? .medium : .regular))
                .lineLimit(1).truncationMode(.tail)
                .padding(.leading, indented || pinned ? 40 : 16).padding(.trailing, 16).padding(.vertical, 6)
                .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                .overlay(alignment: .leading) {
                    if pinned {
                        Image(systemName: "pin.fill").font(.caption).foregroundStyle(.secondary).padding(.leading, 18)
                    }
                }
                .background(chat.current ? Color(uiColor: .tertiarySystemFill) : .clear,
                            in: RoundedRectangle(cornerRadius: 14))
                .contentShape(Rectangle())
        }
        .accessibilityAddTraits(chat.current ? .isSelected : [])
        .accessibilityIdentifier("navigation.recentChat")

        if let labels, chat.editable == true {
            row.contextMenu {
                Button(pinned ? labels.unpin : labels.pin, systemImage: pinned ? "pin.slash" : "pin") {
                    model.editCloudChat(chat.id, pinned ? .unpin : .pin)
                }
                Button(labels.rename, systemImage: "pencil.line") {
                    title = chat.title
                    renaming = true
                }
                Button(labels.archive, systemImage: "archivebox") { model.editCloudChat(chat.id, .archive) }
                    .disabled(chat.removable != true)
                Button(labels.delete, systemImage: "trash", role: .destructive) { deleting = true }
                    .disabled(chat.removable != true)
            }
            .alert(labels.rename, isPresented: $renaming) {
                TextField(labels.rename, text: $title)
                Button(labels.cancel, role: .cancel) {}
                Button(labels.save) { model.editCloudChat(chat.id, .rename(title)) }
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .alert(labels.deleteTitle, isPresented: $deleting) {
                Button(labels.cancel, role: .cancel) {}
                Button(labels.delete, role: .destructive) { model.editCloudChat(chat.id, .delete) }
                    .disabled(chat.removable != true)
            } message: { Text(verbatim: chat.title + "\n\n" + labels.deleteBody) }
        } else { row }
    }
}

struct ConsoleNavigator: View {
    static let headerButtonSize: CGFloat = 44
    static let headerTopInset: CGFloat = 4

    @ObservedObject var model: NavigationModel
    let perform: (ConsoleCatalog.Action) -> Void
    let openWorkspaces: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var query = ""
    @State private var showsSearch = false
    @State private var foldedGroups: Set<String> = []
    @FocusState private var searchFocused: Bool

    private struct CloudGroup: Identifiable {
        let id: String
        let repository: String?
        let chats: [ConsoleCloudChat]
    }

    private func sidebarChats() -> (chats: [ConsoleCloudChat], searchGroups: [CloudGroup]) {
        func pinnedFirst(_ chats: [ConsoleCloudChat]) -> [ConsoleCloudChat] {
            chats.filter { $0.pinned == true } + chats.filter { $0.pinned != true }
        }
        if !showsSearch {
            return (pinnedFirst(model.cloudChats.filter { $0.repository?.isEmpty ?? true }), [])
        }
        let recent = model.cloudChats.filter { chat in
            query.isEmpty ||
                chat.title.localizedCaseInsensitiveContains(query) ||
                (chat.repository?.localizedCaseInsensitiveContains(query) == true)
        }
        var repoOrder: [String] = []
        var repoBuckets: [String: [ConsoleCloudChat]] = [:]
        var loose: [ConsoleCloudChat] = []
        for chat in recent {
            if let repo = chat.repository, !repo.isEmpty {
                if repoBuckets[repo] == nil { repoOrder.append(repo) }
                repoBuckets[repo, default: []].append(chat)
            } else {
                loose.append(chat)
            }
        }
        var groups: [CloudGroup] = repoOrder.compactMap { repo in
            guard let chats = repoBuckets[repo], !chats.isEmpty else { return nil }
            return CloudGroup(id: "repo:" + repo, repository: repo, chats: pinnedFirst(chats))
        }
        if !loose.isEmpty {
            groups.append(CloudGroup(id: "cloud:loose", repository: nil, chats: pinnedFirst(loose)))
        }
        return ([], groups)
    }

    var body: some View {
        let (chats, searchGroups) = sidebarChats()
        let canCreateCloud = model.catalog.action("newCloud") != nil
        VStack(spacing: 0) {
            header.padding(.top, Self.headerTopInset).padding(.bottom, 8)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if !showsSearch {
                        shortcuts
                        Divider().padding(.horizontal, 16).padding(.vertical, 12)
                        Text("Chats")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                            .padding(.horizontal, 16).padding(.vertical, 8)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(chats) { chat in
                            CloudChatRow(chat: chat, model: model, labels: model.historyLabels, indented: false)
                        }
                    }
                    ForEach(searchGroups) { group in
                        let expanded = !query.isEmpty || !foldedGroups.contains(group.id)
                        HStack(spacing: 4) {
                            Button {
                                guard query.isEmpty else { return }
                                if expanded { foldedGroups.insert(group.id) }
                                else { foldedGroups.remove(group.id) }
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: group.repository != nil ? "arrow.triangle.branch" : "icloud")
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 20)
                                        .accessibilityHidden(true)
                                    Group {
                                        if let repo = group.repository {
                                            Text(verbatim: repo)
                                        } else {
                                            Text("Conversations")
                                        }
                                    }
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                        .accessibilityHidden(true)
                                }
                                .padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 6)
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .accessibilityValue(expanded ? Text("Expanded") : Text("Collapsed"))
                            .accessibilityIdentifier("navigation.cloudGroup")

                            if canCreateCloud {
                                Button {
                                    if let repo = group.repository { perform(.newCloudIn(repo)) }
                                    else { perform(.newCloud) }
                                } label: {
                                    Image(systemName: "square.and.pencil")
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(.secondary)
                                        .frame(minWidth: 44, minHeight: 44)
                                }
                                .accessibilityLabel(group.repository.map { Text("New chat in \($0)") } ?? Text("Start a cloud conversation"))
                                .accessibilityIdentifier("navigation.newGroupChat")
                            }
                        }

                        if expanded {
                            ForEach(group.chats) { chat in
                                CloudChatRow(chat: chat, model: model, labels: model.historyLabels, indented: true)
                            }
                        }
                    }
                    if let notice = model.catalog.notice {
                        Text(verbatim: notice).font(.callout).foregroundStyle(.secondary).padding(.horizontal, 16)
                        if let retry = model.catalog.action("retry") {
                            Button(retry.title) { perform(.retry) }.padding(.horizontal, 16).frame(minHeight: 44)
                        }
                    } else if chats.isEmpty && searchGroups.isEmpty {
                        Text(query.isEmpty ? "No cloud conversations yet." : "No matching conversations.")
                            .font(.callout).foregroundStyle(.secondary).padding(.horizontal, 16).padding(.vertical, 8)
                    }
                }
                .padding(.horizontal, 16).padding(.bottom, 12)
            }
            .scrollDismissesKeyboard(.interactively)
            .mask {
                VStack(spacing: 0) {
                    Rectangle()
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                        .frame(height: 12)
                }
            }
            .id(showsSearch)
            if !showsSearch { footer }
        }
        .foregroundStyle(.primary).buttonStyle(.plain)
    }

    @ViewBuilder private var header: some View {
        if showsSearch {
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    if !dynamicTypeSize.isAccessibilitySize {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                    }
                    TextField("Search", text: $query)
                        .accessibilityLabel("Search recent chats").accessibilityIdentifier("navigation.search")
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                        .focused($searchFocused).submitLabel(.search).onSubmit { searchFocused = false }
                        .onAppear { searchFocused = true }
                    if !query.isEmpty {
                        Button { query = ""; searchFocused = true } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                                .dynamicTypeSize(...DynamicTypeSize.xxxLarge).frame(width: 44, height: 44)
                        }.accessibilityLabel("Clear search")
                    }
                }
                .padding(.leading, 14).padding(.trailing, query.isEmpty ? 12 : 0)
                .frame(minHeight: 44).consoleGlass(in: Capsule())
                Button { searchFocused = false; query = ""; showsSearch = false } label: {
                    Label("Done", systemImage: "checkmark").labelStyle(.iconOnly)
                        .font(.title3.weight(.semibold)).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .frame(width: Self.headerButtonSize, height: Self.headerButtonSize).contentShape(Circle())
                }
                .consoleGlass(in: Circle(), interactive: true).accessibilityIdentifier("navigation.endSearch")
            }.padding(.horizontal, 16)
        } else {
            HStack {
                ViewThatFits(in: .horizontal) {
                    Text(verbatim: "MoonBit 365").font(.title2.weight(.semibold)).fixedSize()
                    Image("WelcomeMark").resizable().frame(width: 32, height: 32)
                        .clipShape(RoundedRectangle(cornerRadius: 8)).accessibilityLabel("MoonBit 365")
                }.accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Button { showsSearch = true } label: {
                    Image(systemName: "magnifyingglass").font(.title3.weight(.medium))
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .frame(width: Self.headerButtonSize, height: Self.headerButtonSize).contentShape(Circle())
                }
                .consoleGlass(in: Circle(), interactive: true)
                .accessibilityLabel("Search recent chats").accessibilityIdentifier("navigation.openSearch")
            }.padding(.leading, 32).padding(.trailing, 24)
        }
    }

    @ViewBuilder private var shortcuts: some View {
        if let tool = model.catalog.action("importCloud") {
            Button { perform(.importCloud) } label: {
                shortcutLabel(Text(verbatim: tool.title), icon: tool.symbol)
            }.accessibilityIdentifier("navigation.importCloud")
        }
        Button(action: openWorkspaces) { shortcutLabel(Text("Workspaces"), icon: "folder") }
            .accessibilityIdentifier("navigation.workspaces")
        ForEach(model.catalog.actions.filter { !["newCloud", "importCloud", "settings", "retry"].contains($0.id) }) { tool in
            Button { perform(ConsoleCatalog.Action(id: tool.id)) } label: {
                shortcutLabel(Text(verbatim: tool.title), icon: tool.symbol)
            }.accessibilityIdentifier("navigation." + tool.id)
        }
    }

    private func shortcutLabel(_ title: Text, icon: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.title3.weight(.medium)).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .frame(width: 24).accessibilityHidden(true)
            title.font(.body.weight(.medium))
        }
        .padding(.horizontal, 16).padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if model.catalog.action("newCloud") != nil {
                Button { perform(.newCloud) } label: {
                    Label("New chat", systemImage: "square.and.pencil").font(.headline)
                        .foregroundStyle(.white)
                }
                .consoleButton(prominent: true).controlSize(.large).buttonBorderShape(.capsule).tint(.indigo)
                .accessibilityHint("Start a cloud conversation")
                .accessibilityIdentifier("navigation.newCloud")
            }
            Spacer(minLength: 0)
            if let settings = model.catalog.action("settings") {
                Button { perform(.tool(settings.id)) } label: {
                    Group {
                        if model.catalog.identity.login.isEmpty { Image(systemName: "gearshape").font(.title3) }
                        else { AccountAvatar(name: model.catalog.identity.login, url: model.catalog.identity.avatar) }
                    }.frame(width: 48, height: 48).contentShape(Circle())
                }
                .consoleGlass(in: Circle(), interactive: true)
                .accessibilityLabel(Text(verbatim: settings.title)).accessibilityValue(Text(verbatim: model.catalog.identity.login))
                .accessibilityIdentifier("navigation.settings")
            } else if !model.catalog.identity.login.isEmpty {
                Text(verbatim: model.catalog.identity.login).font(.subheadline.weight(.medium)).lineLimit(1)
            }
        }
        .padding(.horizontal, 24).padding(.vertical, 8)
    }
}

struct AccountAvatar: View {
    let name: String
    let url: URL?

    var body: some View {
        AsyncImage(url: url) { phase in
            if let image = phase.image {
                image.resizable().scaledToFill()
            } else {
                Text(verbatim: String(name.prefix(1)).uppercased())
                    .font(.subheadline.bold()).foregroundStyle(.tint)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.accentColor.opacity(0.13))
            }
        }.frame(width: 32, height: 32).clipShape(Circle()).accessibilityHidden(true)
    }
}
