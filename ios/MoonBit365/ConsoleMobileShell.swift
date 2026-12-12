import WebKit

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
        let completion: (Bool) -> Void
    }
    private var candidates: [String: Hello] = [:]
    private var requests: [String: Request] = [:]

    init(offering capabilities: Set<String>) { offered = capabilities }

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
            guard documentID == nil, candidates[id] == nil, let names = body["capabilities"] as? [String],
                  Set(names).isSubset(of: offered), let href = body["href"] as? String,
                  let url = URL(string: href), Console.isPage(url), Console.isPage(web.url) else { return }
            let hello = Hello(Set(names))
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

    func dispatch(_ action: String, in domain: String, data: Message, web: WKWebView) async -> Bool {
        await withCheckedContinuation { continuation in
            send(action, in: domain, data: data, web: web) { continuation.resume(returning: $0) }
        }
    }

    // Submit on the calling main-actor turn so edits, Return and picker items
    // enter WebKit in their UIKit event order.
    func send(_ action: String, in domain: String, data: Message, web: WKWebView, completion: @escaping (Bool) -> Void = { _ in }) {
        guard capabilities.contains(domain), let documentID else { completion(false); return }
        let id = UUID().uuidString
        let command: Message = ["type": "command", "version": 2, "documentId": documentID, "domain": domain,
                                "requestId": id, "action": action, "data": data]
        requests[id] = Request(domain: domain, completion: completion)
        web.callAsyncJavaScript("return window.consoleMobileShellV2?.dispatch(command) === true",
                                arguments: ["command": command], in: nil, in: .page) { [weak self] result in
            if (try? result.get()) as? Bool != true { self?.finish(id, success: false) }
        }
    }

    private func finish(_ id: String, success: Bool) {
        requests.removeValue(forKey: id)?.completion(success)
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
