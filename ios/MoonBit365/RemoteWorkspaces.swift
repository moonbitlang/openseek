import SwiftUI

/// The remote project browser shares the live console catalog with the sidebar.
struct RemoteWorkspaces: View {
    @ObservedObject var model: NavigationModel
    let perform: (String, String?) -> Void
    let showSidebar: () -> Void
    let close: () -> Void
    @State private var deviceID: String?
    @State private var foldedProjects: Set<String> = []

    private var remote: ConsoleCatalog.Remote { model.catalog.remote }
    private var projects: [ConsoleCatalog.Project] {
        remote.projects.filter { deviceID == nil || $0.channel == deviceID }
    }
    private var recent: [ConsoleCatalog.Chat] {
        remote.recent.filter { deviceID == nil || $0.channel == deviceID }
    }

    var body: some View {
        let projects = self.projects
        let recent = self.recent
        let empty = projects.isEmpty && recent.isEmpty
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
                        if !recent.isEmpty {
                            heading("Recent chats")
                            ForEach(recent) { chat in chatRow(chat) }
                        }
                        if empty && devicesWithNotices.isEmpty && remote.error == nil { emptyState }
                    }
                    .padding(.horizontal, 16).padding(.bottom, 20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .scrollBounceBehavior(.always, axes: .vertical)
            .refreshable { await model.refreshDevices() }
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

    private func deviceFilter(_ device: ConsoleCatalog.Device?) -> some View {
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

    @ViewBuilder private func projectRow(_ project: ConsoleCatalog.Project) -> some View {
        let hasChats = !project.chats.isEmpty || project.hasMore
        let expanded = hasChats && !foldedProjects.contains(project.id)
        let host = remote.devices.first { $0.id == project.channel }
        HStack(spacing: 4) {
            Button {
                if !hasChats { perform("newWork", project.id) }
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
            .disabled(!hasChats && !project.canCreate)
            .accessibilityValue(hasChats ? (expanded ? Text("Expanded") : Text("Collapsed")) : Text(""))
            .accessibilityIdentifier("workspaces.project")
            Button { perform("newWork", project.id) } label: {
                Image(systemName: "square.and.pencil").font(.title3).frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .disabled(!project.canCreate).foregroundStyle(.secondary)
            .accessibilityLabel(Text("New chat in \(project.title)")).accessibilityIdentifier("workspaces.newChat")
        }
        .buttonStyle(.plain)
        if expanded {
            ForEach(project.chats) { chat in chatRow(chat).padding(.leading, 36) }
            if project.hasMore {
                Button("Show more") { perform("more", project.id) }.buttonStyle(.plain)
                    .foregroundStyle(.secondary).padding(.leading, 40).frame(minHeight: 44)
            }
        }
    }

    private func chatRow(_ chat: ConsoleCatalog.Chat) -> some View {
        Button { perform("chat", chat.id) } label: {
            Text(verbatim: chat.title).lineLimit(2).multilineTextAlignment(.leading)
                .padding(.horizontal, 4).frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                .background(chat.current ? Color(uiColor: .secondarySystemFill) : .clear, in: RoundedRectangle(cornerRadius: 10))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(chat.current ? .isSelected : [])
        .accessibilityIdentifier("workspaces.chat")
    }

    private func projectNotice(_ notice: ConsoleCatalog.Device.ProjectNotice, for device: ConsoleCatalog.Device) -> some View {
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
