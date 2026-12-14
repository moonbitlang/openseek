import SwiftUI

struct ConsoleWorkspaces: Decodable {
    struct Project: Decodable, Identifiable {
        struct ID: Decodable, Hashable {
            let account, channel, root: String
        }
        struct Chat: Decodable, Identifiable {
            let session, title: String
            let current: Bool
            let canOpen: Bool?
            var id: String { session }
            var actions: [String]? = nil
            var offersOpen: Bool { actions?.contains("openConversation") ?? (canOpen == true) }
        }
        let id: ID
        let title: String
        let current: Bool
        let canCreate, hasMore: Bool?
        let chats: [Chat]
        var actions: [String]? = nil
        var offersNewChat: Bool { actions?.contains("newConversation") ?? (canCreate == true) }
        var offersMore: Bool { actions?.contains("showMore") ?? (hasMore == true) }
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

    enum Action {
        case newConversation(Project.ID)
        case openConversation(Project.ID, session: String)
        case showMore(Project.ID)

        var project: Project.ID {
            switch self {
            case let .newConversation(id), let .openConversation(id, _), let .showMore(id): id
            }
        }

        var name: String {
            switch self {
            case .newConversation: "newConversation"
            case .openConversation: "openConversation"
            case .showMore: "showMore"
            }
        }
    }

    let account: String?
    let devices: [Device]
    let projects: [Project]
    let loading, inWorkspace: Bool
    let error: String?
    var canRefresh: Bool? = nil
    var scope: String? = nil
    var actions: [String]? = nil
    var offersRefresh: Bool { actions?.contains("refreshDevices") ?? canRefresh ?? (account != nil) }

    static let waiting = ConsoleWorkspaces(account: nil, devices: [], projects: [], loading: true,
                                           inWorkspace: false, error: nil)

    func displayName(for device: Device) -> String {
        let peers = devices.filter { $0.id != device.id && $0.name == device.name }
        guard !peers.isEmpty else { return device.name }
        if let host = device.hostname, !host.isEmpty, host != device.name, !peers.contains(where: { $0.hostname == host }) {
            return "\(device.name) · \(host)"
        }
        return "\(device.name) · \(device.id.dropFirst("remote.".count))"
    }
}

struct RemoteWorkspaces: View {
    @ObservedObject var model: NavigationModel
    let showSidebar: () -> Void
    let close: () -> Void
    @State private var deviceID: String?
    @State private var foldedProjects: Set<ConsoleWorkspaces.Project.ID> = []

    private var remote: ConsoleWorkspaces { model.workspaces }
    private var projects: [ConsoleWorkspaces.Project] {
        remote.projects.filter { deviceID == nil || $0.id.channel == deviceID }
    }

    var body: some View {
        let projects = self.projects
        let empty = projects.isEmpty
        let devicesWithNotices = remote.devices.filter { device in
            guard let notice = device.projectNotice, deviceID == nil || deviceID == device.id else { return false }
            return empty || notice.kind != .loading
        }
        return NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ScrollView(.horizontal) {
                        HStack(spacing: 6) {
                            deviceFilter(nil)
                            ForEach(remote.devices) { device in deviceFilter(device) }
                        }
                        .padding(.horizontal, 16).padding(.vertical, 6)
                    }
                    .scrollIndicators(.hidden).fixedSize(horizontal: false, vertical: true)

                    LazyVStack(alignment: .leading, spacing: 0) {
                        if let error = remote.error {
                            Text(verbatim: error).font(.callout).foregroundStyle(.secondary).padding(.top, 24)
                        }
                        ForEach(devicesWithNotices) { device in
                            if let notice = device.projectNotice { projectNotice(notice, for: device) }
                        }
                        if !projects.isEmpty {
                            heading("Projects")
                            ForEach(projects) { project in projectRow(project) }
                        }
                        if empty && devicesWithNotices.isEmpty && remote.error == nil { emptyState }
                    }
                    .padding(.horizontal, 16).padding(.bottom, 20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .scrollBounceBehavior(.always, axes: .vertical)
            .refreshable {
                if let account = remote.account, remote.offersRefresh { await model.refreshDevices(account) }
            }
            .accessibilityIdentifier("workspaces.list")
            .background(Color(uiColor: .systemBackground))
            .navigationTitle("Remote workspaces").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(action: showSidebar) { Image(systemName: "sidebar.left") }
                        .accessibilityLabel("Open sidebar").accessibilityIdentifier("workspaces.sidebar")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: close) { Image(systemName: "xmark") }
                        .accessibilityLabel("Back to chat").accessibilityIdentifier("workspaces.close")
                }
            }
            .onChange(of: remote.devices.map(\.id)) { _, ids in
                if let deviceID, !ids.contains(deviceID) { self.deviceID = nil }
            }
        }
        .tint(.primary)
    }

    private func deviceFilter(_ device: ConsoleWorkspaces.Device?) -> some View {
        let selected = deviceID == device?.id
        return Button {
            deviceID = device?.id
        } label: {
            HStack(spacing: 6) {
                if let device {
                    if device.projectNotice?.kind == .incompatible {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    } else {
                        Circle().fill(device.online ? Color.green : Color.secondary).frame(width: 6, height: 6)
                    }
                    Image(systemName: "laptopcomputer")
                    Text(verbatim: remote.displayName(for: device))
                    if !device.online { Text("Offline").font(.caption) }
                } else {
                    Text("All")
                }
            }
            .font(.body.weight(selected ? .semibold : .regular))
            .lineLimit(1).fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 14).frame(minHeight: 44)
            .background {
                if selected { Color.clear.consoleGlass(in: Capsule(), interactive: true) }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain).foregroundStyle(selected ? .primary : .secondary)
        .accessibilityLabel(device.map { Text(verbatim: remote.displayName(for: $0)) } ?? Text("All"))
        .accessibilityValue(device.map { device in
            device.projectNotice.map { Text(verbatim: $0.text) } ?? (device.online ? Text("Online") : Text("Offline"))
        } ?? Text(""))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(device.map { "workspaces.device." + $0.id } ?? "workspaces.all")
    }

    private func heading(_ title: LocalizedStringKey) -> some View {
        Text(title).font(.headline).padding(.top, 18).padding(.bottom, 8).accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private func projectRow(_ project: ConsoleWorkspaces.Project) -> some View {
        let hasChats = !project.chats.isEmpty || project.offersMore
        let expanded = hasChats && !foldedProjects.contains(project.id)
        let host = remote.devices.first { $0.id == project.id.channel }
        HStack(spacing: 4) {
            Button {
                if !hasChats { model.workspaceAction(.newConversation(project.id)) }
                else if expanded { foldedProjects.insert(project.id) }
                else { foldedProjects.remove(project.id) }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: expanded || project.current ? "folder.fill" : "folder").frame(width: 24)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: project.title).font(.body.weight(.semibold)).lineLimit(2)
                        if deviceID == nil && remote.devices.count > 1, let host {
                            Text(verbatim: remote.displayName(for: host)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).contentShape(Rectangle())
            }
            .disabled(!hasChats && !project.offersNewChat)
            .accessibilityValue(hasChats ? (expanded ? Text("Expanded") : Text("Collapsed")) : Text(""))
            .accessibilityIdentifier("workspaces.project")
            Button { model.workspaceAction(.newConversation(project.id)) } label: {
                Image(systemName: "square.and.pencil").font(.title3).frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .disabled(!project.offersNewChat).foregroundStyle(.secondary)
            .accessibilityLabel(Text("New chat in \(project.title)")).accessibilityIdentifier("workspaces.newChat")
        }
        .buttonStyle(.plain)
        if expanded {
            ForEach(project.chats) { chat in chatRow(chat, in: project.id).padding(.leading, 36) }
            if project.offersMore {
                Button("Show more") { model.workspaceAction(.showMore(project.id)) }.buttonStyle(.plain)
                    .foregroundStyle(.secondary).padding(.leading, 40).frame(minHeight: 44)
            }
        }
    }

    private func chatRow(_ chat: ConsoleWorkspaces.Project.Chat, in project: ConsoleWorkspaces.Project.ID) -> some View {
        Button { model.workspaceAction(.openConversation(project, session: chat.session)) } label: {
            Text(verbatim: chat.title).lineLimit(2).multilineTextAlignment(.leading)
                .padding(.horizontal, 4).frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                .background(chat.current ? Color(uiColor: .secondarySystemFill) : .clear, in: RoundedRectangle(cornerRadius: 10))
                .contentShape(Rectangle())
        }
        .disabled(!chat.offersOpen)
        .buttonStyle(.plain).accessibilityAddTraits(chat.current ? .isSelected : [])
        .accessibilityIdentifier("workspaces.chat")
    }

    private func projectNotice(_ notice: ConsoleWorkspaces.Device.ProjectNotice, for device: ConsoleWorkspaces.Device) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if deviceID == nil && remote.devices.count > 1 {
                Text(verbatim: remote.displayName(for: device)).font(.headline)
            }
            if notice.kind == .loading {
                ProgressView { Text(verbatim: notice.text) }
                    .accessibilityIdentifier("workspaces.loadingProjects")
            } else {
                Text(verbatim: notice.text).fontWeight(.semibold)
            }
        }
        .font(.callout).padding(.top, 24)
    }

    @ViewBuilder private var emptyState: some View {
        VStack(alignment: .leading, spacing: 8) {
            if remote.loading {
                ProgressView("Loading devices…")
            } else if let device = remote.devices.first(where: { $0.id == deviceID }) {
                if device.online { Text("No projects on this computer.") }
                else { Text("This computer is offline.") }
            } else if !remote.devices.isEmpty && remote.devices.allSatisfy({ !$0.online }) {
                Text("All computers are offline.")
            } else {
                Text("On your Mac, open a project and turn on Remote access with the same account.")
            }
        }
        .font(.callout).foregroundStyle(.secondary).padding(.top, 24)
    }
}
