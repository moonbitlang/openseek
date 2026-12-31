import Foundation

struct PushOwner: Decodable, Equatable {
    let account: String
    let scope: String
}

enum PushEvent: String {
    case offer, enable, settings, enabled, registrationFailed, disabled
}

enum PushDevice: Equatable {
    case off, registering, blocked, failed
    case ready(environment: String, token: String)

    init(token: Data, entitlement: String?) {
        guard (1...256).contains(token.count) else { self = .failed; return }
        let environment: String
        switch entitlement {
        case "development": environment = "sandbox"
        case "production": environment = "production"
        default: self = .failed; return
        }
        self = .ready(environment: environment, token: token.map { String(format: "%02x", $0) }.joined())
    }

    var data: [String: String] {
        switch self {
        case .off: ["status": "off"]
        case .registering: ["status": "registering"]
        case .blocked: ["status": "blocked"]
        case .failed: ["status": "failed"]
        case let .ready(environment, token):
            ["status": "ready", "environment": environment, "deviceToken": token]
        }
    }
}

struct PushTarget: Equatable {
    let path: String
    let isTest: Bool

    init?(_ info: [AnyHashable: Any]) {
        guard let kind = info["kind"] as? String, let path = info["url"] as? String,
              path.hasPrefix("/"), !path.contains(where: { "?#\\".contains($0) }) else { return nil }
        let parts = path.dropFirst().split(separator: "/", omittingEmptySubsequences: false)
        func valid(_ segment: Substring) -> Bool {
            guard let id = segment.removingPercentEncoding else { return false }
            return !id.isEmpty && id != "." && id != ".." && id.rangeOfCharacter(from: .controlCharacters) == nil
        }
        switch kind {
        case "test" where path == "/cloud": break
        case "cloud_finished" where parts.count == 3 && parts[0] == "cloud" && parts[1] == "session" && valid(parts[2]): break
        case "finished", "approval":
            guard parts.count == 5, parts[0] == "device", valid(parts[1]), parts[2] == "chat",
                  parts[3] == "session", valid(parts[4]) else { return nil }
        default: return nil
        }
        self.path = path
        isTest = kind == "test"
    }

    func shouldPresent(over visibleChat: URL?) -> Bool {
        isTest || visibleChat?.path(percentEncoded: true) != path
    }
}

// The bundled webarchive has isolated storage. Keep only the local choice
// and the owner of delivered notifications across launches, never APNs tokens.
struct PushSession {
    let defaults: UserDefaults
    private let accountKey = "console.push.owner"
    private let sinceKey = "console.push.since"
    private(set) var owner: PushOwner?
    private var pending: PushTarget?

    init(defaults: UserDefaults) { self.defaults = defaults }

    private func key(_ account: String) -> String { "console.push.enabled." + account }

    subscript(account: String) -> Bool? {
        get { defaults.object(forKey: key(account)) as? Bool }
        nonmutating set { defaults.set(newValue, forKey: key(account)) }
    }

    // Document replacement suspends delivery without signing the account out.
    mutating func bind(_ next: PushOwner?) -> Bool {
        owner = next
        guard let next, defaults.string(forKey: accountKey) != next.account else { return false }
        pending = nil
        defaults.set(next.account, forKey: accountKey)
        defaults.set(Date(), forKey: sinceKey)
        return true
    }

    mutating func signedOut() {
        owner = nil
        pending = nil
        defaults.removeObject(forKey: accountKey)
        defaults.removeObject(forKey: sinceKey)
    }

    func accepts(deliveredAt date: Date) -> Bool {
        guard let account = defaults.string(forKey: accountKey), self[account] == true,
              let since = defaults.object(forKey: sinceKey) as? Date else { return false }
        return date >= since
    }

    mutating func enqueue(_ target: PushTarget, deliveredAt date: Date) {
        if accepts(deliveredAt: date) { pending = target }
    }

    mutating func takePending() -> (PushOwner, String)? {
        guard let owner, let pending else { return nil }
        self.pending = nil
        return self[owner.account] == true ? (owner, pending.path) : nil
    }
}
