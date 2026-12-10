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
    struct Chat: Decodable, Identifiable {
        let id, title: String
        let current: Bool
        let channel: String?
    }
    struct Project: Decodable, Identifiable {
        let id, title, channel: String
        let current, canCreate, hasMore: Bool
        let chats: [Chat]
    }
    struct Device: Decodable, Identifiable {
        struct ProjectNotice: Decodable {
            enum Kind: String, Decodable { case incompatible, loading, failed }
            let kind: Kind
            let text: String
        }
        let id, name: String
        let hostname: String?
        let online: Bool
        let projectNotice: ProjectNotice?
    }
    struct Remote: Decodable {
        let devices: [Device]
        let projects: [Project]
        let loading: Bool
        let error: String?

        func displayName(for device: Device) -> String {
            let peers = devices.filter { $0.id != device.id && $0.name == device.name }
            guard !peers.isEmpty else { return device.name }
            if let host = device.hostname, !host.isEmpty, host != device.name, !peers.contains(where: { $0.hostname == host }) {
                return "\(device.name) · \(host)"
            }
            return "\(device.name) · \(device.id.dropFirst("remote.".count))"
        }
    }
    struct Tool: Decodable, Identifiable {
        let id, title: String
        let enabled: Bool
        var symbol: String {
            switch id {
            case "skills": "puzzlepiece.extension"
            case "scheduled": "calendar.badge.clock"
            default: "square.grid.2x2"
            }
        }
    }
    let tools: [Tool]
    let remote: Remote
    let canCreate, canImport, canRetry, inWorkspace: Bool
    let notice, account: String
    let avatar: URL?
}

final class NavigationModel: ObservableObject {
    @Published var catalog: ConsoleCatalog
    @Published var cloudChats: [ConsoleCloudChat]
    let openCloudChat: @MainActor (ConsoleCloudChat.ID) -> Void
    let refreshDevices: @MainActor () async -> Void
    init(_ catalog: ConsoleCatalog, cloudChats: [ConsoleCloudChat],
         openCloudChat: @escaping @MainActor (ConsoleCloudChat.ID) -> Void,
         refreshDevices: @escaping @MainActor () async -> Void) {
        self.catalog = catalog
        self.cloudChats = cloudChats
        self.openCloudChat = openCloudChat
        self.refreshDevices = refreshDevices
    }
}

struct ConsoleNavigator: View {
    @ObservedObject var model: NavigationModel
    let perform: (String, String?) -> Void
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
                    if !model.catalog.notice.isEmpty {
                        Text(verbatim: model.catalog.notice).font(.callout).foregroundStyle(.secondary).padding(.horizontal, 16)
                        if model.catalog.canRetry { Button("Retry") { perform("retry", nil) }.padding(.horizontal, 16).frame(minHeight: 44) }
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
        Button { perform("importCloud", nil) } label: {
            shortcutLabel(Text("Import conversation"), icon: "square.and.arrow.down")
        }
        .disabled(!model.catalog.canImport).accessibilityHint("Import into Cloud chats")
        .accessibilityIdentifier("navigation.importCloud")
        Button(action: openWorkspaces) { shortcutLabel(Text("Workspaces"), icon: "folder") }
            .accessibilityIdentifier("navigation.workspaces")
        ForEach(model.catalog.tools.filter { $0.id != "settings" }) { tool in
            Button { perform("tool", tool.id) } label: {
                shortcutLabel(Text(verbatim: tool.title), icon: tool.symbol)
            }.disabled(!tool.enabled).accessibilityIdentifier("navigation." + tool.id)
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
            Button { perform("newCloud", nil) } label: {
                Label("New chat", systemImage: "square.and.pencil").font(.headline)
                    .foregroundStyle(.white)
            }
            .consoleButton(prominent: true).controlSize(.large).buttonBorderShape(.capsule).tint(.indigo)
            .disabled(!model.catalog.canCreate).accessibilityHint("Start a cloud conversation")
            .accessibilityIdentifier("navigation.newCloud")
            Spacer(minLength: 0)
            if let settings = model.catalog.tools.first(where: { $0.id == "settings" }) {
                Button { perform("tool", settings.id) } label: {
                    Group {
                        if model.catalog.account.isEmpty { Image(systemName: "gearshape").font(.title3) }
                        else { AccountAvatar(name: model.catalog.account, url: model.catalog.avatar) }
                    }.frame(width: 48, height: 48).contentShape(Circle())
                }
                .consoleGlass(in: Circle(), interactive: true).disabled(!settings.enabled)
                .accessibilityLabel(Text(verbatim: settings.title)).accessibilityValue(Text(verbatim: model.catalog.account))
                .accessibilityIdentifier("navigation.settings")
            } else if !model.catalog.account.isEmpty {
                Text(verbatim: model.catalog.account).font(.subheadline.weight(.medium)).lineLimit(1)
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
