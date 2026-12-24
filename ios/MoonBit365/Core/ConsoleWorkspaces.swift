struct ConsoleWorkspaces: Decodable {
    struct Project: Decodable, Identifiable {
        struct ID: Decodable, Hashable {
            let account, channel, root: String
        }
        struct Chat: Decodable, Identifiable {
            let session, title: String
            let worktree: String?
            let current: Bool
            var id: String { session }
            let actions: [String]
            var offersOpen: Bool { actions.contains("openConversation") }
        }
        let id: ID
        let title: String
        let current: Bool
        let chats: [Chat]
        let actions: [String]
        var offersNewChat: Bool { actions.contains("newConversation") }
        var offersMore: Bool { actions.contains("showMore") }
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
    var scope: String? = nil
    let actions: [String]
    var offersRefresh: Bool { actions.contains("refreshDevices") }

    static let waiting = ConsoleWorkspaces(account: nil, devices: [], projects: [], loading: true,
                                           inWorkspace: false, error: nil, actions: [])

    func displayName(for device: Device) -> String {
        let peers = devices.filter { $0.id != device.id && $0.name == device.name }
        guard !peers.isEmpty else { return device.name }
        if let host = device.hostname, !host.isEmpty, host != device.name, !peers.contains(where: { $0.hostname == host }) {
            return "\(device.name) · \(host)"
        }
        return "\(device.name) · \(device.id.dropFirst("remote.".count))"
    }
}
