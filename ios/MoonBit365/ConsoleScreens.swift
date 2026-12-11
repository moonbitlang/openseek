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
    let id: ID
    let title: String
    let current: Bool
}

struct ConsoleCatalog: Decodable {
    enum Action: Equatable {
        case newCloud, importCloud, retry, tool(String)

        var id: String {
            switch self {
            case .newCloud: "newCloud"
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
    let tools: [Tool]?
    let canCreate, canImport, canRetry: Bool?
    let notice: String?
    let account: String
    let identity: Identity
    var actions: [Tool]? = nil
    var scope: String? = nil

    func action(_ id: String) -> Tool? { actions?.first { $0.id == id } }
}

final class NavigationModel: ObservableObject {
    @Published var catalog: ConsoleCatalog
    @Published var cloudChats: [ConsoleCloudChat]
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

struct ConsoleNavigator: View {
    @ObservedObject var model: NavigationModel
    let perform: (ConsoleCatalog.Action) -> Void
    let openWorkspaces: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var query = ""
    @State private var showsSearch = false
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            header.padding(.top, 4).padding(.bottom, 8)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if !showsSearch {
                        shortcuts
                        Divider().padding(.horizontal, 16).padding(.vertical, 12)
                    }
                    Text("Recent chats").font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                        .padding(.horizontal, 16).padding(.vertical, 6)
                        .accessibilityAddTraits(.isHeader)
                    let recent = model.cloudChats.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) }
                    ForEach(recent) { chat in
                        Button { model.openCloudChat(chat.id) } label: {
                            Text(verbatim: chat.title)
                                .font(.body.weight(chat.current ? .medium : .regular))
                                .lineLimit(1).truncationMode(.tail)
                                .padding(.horizontal, 16).padding(.vertical, 6)
                                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                                .background(chat.current ? Color(uiColor: .tertiarySystemFill) : .clear,
                                            in: RoundedRectangle(cornerRadius: 14))
                                .contentShape(Rectangle())
                        }
                        .accessibilityAddTraits(chat.current ? .isSelected : [])
                        .accessibilityIdentifier("navigation.recentChat")
                    }
                    if let notice = model.catalog.notice {
                        Text(verbatim: notice).font(.callout).foregroundStyle(.secondary).padding(.horizontal, 16)
                        if let retry = model.catalog.action("retry") {
                            Button(retry.title) { perform(.retry) }.padding(.horizontal, 16).frame(minHeight: 44)
                        } else if model.catalog.actions == nil && model.catalog.canRetry == true {
                            Button("Retry") { perform(.retry) }.padding(.horizontal, 16).frame(minHeight: 44)
                        }
                    } else if recent.isEmpty {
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
                        .frame(width: 44, height: 44).contentShape(Circle())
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
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge).frame(width: 44, height: 44).contentShape(Circle())
                }
                .consoleGlass(in: Circle(), interactive: true)
                .accessibilityLabel("Search recent chats").accessibilityIdentifier("navigation.openSearch")
            }.padding(.leading, 32).padding(.trailing, 24)
        }
    }

    @ViewBuilder private var shortcuts: some View {
        if model.catalog.actions == nil {
            Button { perform(.importCloud) } label: {
                shortcutLabel(Text("Import conversation"), icon: "square.and.arrow.down")
            }
            .disabled(model.catalog.canImport != true).accessibilityHint("Import into Cloud chats")
            .accessibilityIdentifier("navigation.importCloud")
        }
        Button(action: openWorkspaces) { shortcutLabel(Text("Workspaces"), icon: "folder") }
            .accessibilityIdentifier("navigation.workspaces")
        let items = model.catalog.actions ?? model.catalog.tools ?? []
        ForEach(items.filter { !["newCloud", "settings", "retry"].contains($0.id) }) { tool in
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
            let create = model.catalog.action("newCloud")
            if create != nil || model.catalog.actions == nil {
                Button { perform(.newCloud) } label: {
                    Label {
                        if let create { Text(verbatim: create.title) } else { Text("New chat") }
                    } icon: { Image(systemName: "square.and.pencil") }
                        .font(.headline).foregroundStyle(.white)
                }
                .consoleButton(prominent: true).controlSize(.large).buttonBorderShape(.capsule).tint(.indigo)
                .disabled(create == nil && model.catalog.canCreate != true).accessibilityHint("Start a cloud conversation")
                .accessibilityIdentifier("navigation.newCloud")
            }
            Spacer(minLength: 0)
            if let settings = (model.catalog.actions ?? model.catalog.tools ?? []).first(where: { $0.id == "settings" }) {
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
