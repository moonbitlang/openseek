import WebKit

enum MobileCommand {
    enum Control: String {
        case questions, notifications, contextMenu, documentToolbar
        case chatHeader, skills, settingsNavigation, settingsAppearance, settingsDevices, settingsMCP
        case settingsGeneral, settingsEngine, settingsData, skillsContent, schedules, recovery
        case transfers, apiSetup, deviceDialogs, projectPicker
    }

    case history(ConsoleCloudChat.ID, ConsoleCloudChat.Action)
    static func open(_ id: ConsoleCloudChat.ID) -> Self { .history(id, .open) }
    case sidebar(ConsoleCatalog.Action, account: String, scope: String)
    case workspace(ConsoleWorkspaces.Action, scope: String)
    case refreshDevices(account: String, scope: String)
    case pushDevice(PushOwner, PushDevice)
    case openPush(PushOwner, String)
    case control(Control, token: String, id: String)
    case edit(Control, token: String, id: String, value: String)
    case jumpToLatest(token: String)
    case composer(ComposerInput, token: String)
    case prepared(token: String, available: Bool)
    case keyboard(token: String, moving: Bool, visible: Bool)

    var wire: (domain: String, action: String, data: [String: Any]) {
        switch self {
        case let .pushDevice(owner, device):
            var data = device.data
            data["account"] = owner.account
            data["scope"] = owner.scope
            return ("nativePush", "device", data)
        case let .openPush(owner, path):
            return ("nativePush", "open", ["account": owner.account, "scope": owner.scope, "path": path])
        case let .history(id, action):
            var data = ["account": id.account, "session": id.session]
            if case let .rename(title) = action { data["title"] = title }
            return ("cloudHistory", action.name, data)
        case let .sidebar(action, account, scope):
            return ("sidebar", action.id, ["account": account, "scope": scope])
        case let .workspace(action, scope):
            let id = action.project
            var data = ["account": id.account, "scope": scope, "channel": id.channel, "root": id.root]
            if case let .openConversation(_, session) = action { data["session"] = session }
            return ("workspaces", action.name, data)
        case let .refreshDevices(account, scope):
            return ("workspaces", "refreshDevices", ["account": account, "scope": scope])
        case let .control(domain, token, id):
            return (domain.rawValue, id, ["token": token])
        case let .edit(domain, token, id, value):
            return (domain.rawValue, id, ["token": token, "value": value])
        case let .jumpToLatest(token):
            return ("transcript", "jumpToLatest", ["token": token])
        case let .composer(input, token):
            var (action, data) = input.wire
            data["token"] = token
            return ("composer", action, data)
        case let .prepared(token, available):
            return ("hostedSurfaces", "prepared", ["token": token, "available": available])
        case let .keyboard(token, moving, visible):
            return ("hostedSurfaces", "keyboard", ["token": token, "moving": moving, "visible": visible])
        }
    }
}

/// The host offers its capabilities before the shared frontend chooses its root.
/// Each committed main document negotiates independently.
@MainActor final class ConsoleMobileShell {
    typealias Message = [String: Any]
    static let channel = "consoleMobileShellV2"
    let offered: Set<String>
    private(set) var documentID: String?
    private(set) var capabilities = Set<String>()

    private final class Hello {
        let capabilities: Set<String>
        var messages: [Message] = []
        init(_ capabilities: Set<String>) { self.capabilities = capabilities }
    }
    private struct Request {
        let domain: String
        let timeout: Task<Void, Never>
        let completion: (Bool) -> Void
    }
    private var candidates: [String: Hello] = [:]
    private var requests: [String: Request] = [:]
    private let resultTimeout: Duration

    init(offering capabilities: Set<String>, resultTimeout: Duration = .seconds(60)) {
        offered = capabilities
        self.resultTimeout = resultTimeout
    }

    func install(in scripts: WKUserContentController, handler: WKScriptMessageHandler) {
        let descriptor = ["version": 2, "capabilities": offered.sorted()] as Message
        let encoded = try! JSONSerialization.data(withJSONObject: descriptor)
        scripts.add(handler, contentWorld: .page, name: Self.channel)
        scripts.addUserScript(WKUserScript(source: "window.seekMoonMobileShellHost = " + String(decoding: encoded, as: UTF8.self),
                                           injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
    }

    func receive(_ value: Any, in web: WKWebView, didNegotiate: @escaping () -> Void,
                 deliver: @escaping (String, String, Any?) -> Void) {
        guard let body = value as? Message, let version = body["version"] as? Int, version == 2,
              let id = body["documentId"] as? String, !id.isEmpty,
              let type = body["type"] as? String else { return }
        if type == "hello" {
            guard documentID == nil, candidates[id] == nil,
                  let names = body["capabilities"] as? [String], !names.isEmpty,
                  let href = body["href"] as? String,
                  let url = URL(string: href), Console.isPage(url), Console.isPage(web.url) else { return }
            let selected = Set(names)
            guard selected.count == names.count, selected.isSubset(of: offered) else { return }
            let hello = Hello(selected)
            candidates[id] = hello
            // A queued hello from a replaced document can have the exact same URL.
            web.callAsyncJavaScript("return window.consoleMobileShellV2?.documentId === id", arguments: ["id": id],
                                    in: nil, in: .page) { [weak self] result in
                guard let self, candidates.removeValue(forKey: id) === hello,
                      (try? result.get()) as? Bool == true else { return }
                candidates.removeAll()
                documentID = id
                capabilities = hello.capabilities
                didNegotiate()
                for message in hello.messages where documentID == id { route(message, deliver: deliver) }
            }
        } else if documentID == id {
            route(body, deliver: deliver)
        } else {
            candidates[id]?.messages.append(body)
        }
    }

    private func route(_ message: Message, deliver: (String, String, Any?) -> Void) {
        guard let domain = message["domain"] as? String, capabilities.contains(domain),
              let type = message["type"] as? String else { return }
        switch type {
        case "state", "event": deliver(type, domain, message["data"])
        case "result":
            guard let id = message["requestId"] as? String, requests[id]?.domain == domain,
                  let status = message["status"] as? String else { return }
            switch status {
            case "completed": finish(id, success: true)
            case "rejected", "failed": finish(id, success: false)
            default: break
            }
        default: break
        }
    }

    func dispatch(_ input: MobileCommand, web: WKWebView) async -> Bool {
        await withCheckedContinuation { continuation in
            send(input, web: web) { continuation.resume(returning: $0) }
        }
    }

    // Submit on the calling main-actor turn so edits, Return and picker items
    // enter WebKit in their UIKit event order.
    func send(_ input: MobileCommand, web: WKWebView, completion: ((Bool) -> Void)? = nil) {
        let (domain, action, data) = input.wire
        guard capabilities.contains(domain), let documentID else { completion?(false); return }
        let id = UUID().uuidString
        let command: Message = ["type": "command", "version": 2, "documentId": documentID, "domain": domain,
                                "requestId": id, "action": action, "data": data]
        // A lost result doesn't tell us whether the action ran. Release the
        // waiter without resubmitting it, and skip timers for one-way edits.
        if let completion {
            let timeout = Task { [weak self, resultTimeout] in
                do { try await Task.sleep(for: resultTimeout) } catch { return }
                self?.finish(id, success: false)
            }
            requests[id] = Request(domain: domain, timeout: timeout, completion: completion)
        }
        web.callAsyncJavaScript("return window.consoleMobileShellV2?.dispatch(command) === true",
                                arguments: ["command": command], in: nil, in: .page) { [weak self] result in
            if (try? result.get()) as? Bool != true { self?.finish(id, success: false) }
        }
    }

    private func finish(_ id: String, success: Bool) {
        guard let request = requests.removeValue(forKey: id) else { return }
        request.timeout.cancel()
        request.completion(success)
    }

    func cancelRequests(in domains: Set<String>) {
        for (id, request) in requests where domains.contains(request.domain) { finish(id, success: false) }
    }

    func reset() {
        candidates.removeAll()
        cancelRequests(in: capabilities)
        capabilities.removeAll()
        documentID = nil
    }
}
