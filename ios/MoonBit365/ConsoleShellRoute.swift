import UIKit

// ConsoleMobileShell checks the document and negotiated domains. Keep wire
// decoding here so the navigation coordinator only applies local state.
extension ConsoleNavigation {
    enum PageState: String { case loading, ready, chat, signIn, unavailable, crashed }

    struct ChatHeaderMenu: Decodable, Equatable {
        struct Item: Decodable, Equatable {
            let id: String
            let title: String
        }
        let token: String
        let actions: [Item]
    }

    struct Presentation: Decodable {
        enum Kind: String, Decodable { case none, web, skills, settings, schedules, transfers, apiSetup, deviceDialogs, projectPicker }
        let kind: Kind
        let page: String?
        let presentationId: String
        let accountScope: String?

        // A negotiated toolbar alone can still leave the body to WebKit.
        var contentDomain: MobileCommand.Control? {
            switch kind {
            case .none, .web: nil
            case .skills: .skillsContent
            case .settings:
                switch page {
                case "overview": .settingsNavigation
                case "general": .settingsGeneral
                case "data": .settingsData
                case "engine": .settingsEngine
                case "appearance": .settingsAppearance
                case "remote": .settingsDevices
                case "connectors": .settingsMCP
                default: nil
                }
            default: MobileCommand.Control(rawValue: kind.rawValue)
            }
        }
    }

    struct Appearance: Decodable {
        enum Mode: String, Decodable { case system, light, dark }
        let mode: Mode
        let canvas: [Int]
        var rgb: [CGFloat]? {
            guard canvas.count == 3, canvas.allSatisfy({ (0...255).contains($0) }) else { return nil }
            return canvas.map { CGFloat($0) }
        }
    }

    struct History: Decodable {
        let account: String?
        let chats: [ConsoleCloudChat]
        let undo: ConsoleCloudChat.ID?
        let labels: ConsoleCloudChat.Labels?
    }

    static func decode<T: Decodable>(_ type: T.Type, _ payload: Any?) -> T? {
        guard let payload, JSONSerialization.isValidJSONObject(payload),
              let json = try? JSONSerialization.data(withJSONObject: payload) else { return nil }
        return try? JSONDecoder().decode(type, from: json)
    }

    struct RenderedPage {
        let state: PageState
        let url: URL
        let inline: Bool
        let reason: String?

        init?(_ body: [String: Any]?) {
            guard let raw = body?["state"] as? String, let state = PageState(rawValue: raw),
                  let href = body?["href"] as? String, let url = URL(string: href), Console.isPage(url),
                  state != .loading || body?["inline"] is Bool,
                  state != .unavailable || body?["reason"] is String else { return nil }
            self.state = state
            self.url = url
            inline = body?["inline"] as? Bool == true
            reason = body?["reason"] as? String
        }
    }

    enum Route {
        case signedOut, focus(String), backdrop(String?), openDrawer(String, String), authorize(String, URL)
        case appearance(Appearance?), composer(ConsoleComposer.State?), controls(ComposerControls?)
        case hosted(ConsoleHostedGlass.Placement?), page(RenderedPage?), account(String?, String?, cleared: Bool)
        case history(History?), sidebar(ConsoleCatalog?), workspaces(ConsoleWorkspaces?)
        case presentation(Presentation?), panel
        case pushOwner(PushOwner?), pushEvent(PushOwner, PushEvent)
    }

    static func route(_ type: String, domain: String, payload: Any?) -> Route? {
        let body = payload as? [String: Any]
        if type == "event" {
            guard let body, let event = body["event"] as? String else { return nil }
            let token = body["token"] as? String
            switch (domain, event) {
            case ("account", "signedOut"): return .signedOut
            case ("nativePush", _):
                guard let owner = decode(PushOwner.self, payload), let action = PushEvent(rawValue: event) else { return nil }
                return .pushEvent(owner, action)
            case ("composer", "focus"): return token.map(Route.focus)
            case ("hostedSurfaces", "backdrop"): return .backdrop(token)
            case ("sidebar", "open"):
                guard let account = body["account"] as? String, let scope = body["scope"] as? String else { return nil }
                return .openDrawer(account, scope)
            case ("settingsMCP", "openAuthorization"):
                guard let token, let href = body["url"] as? String, let url = URL(string: href), url.host != nil,
                      ["https", "http"].contains(url.scheme?.lowercased()) else { return nil }
                return .authorize(token, url)
            default: return nil
            }
        }
        switch domain {
        case "appearance": return .appearance(decode(Appearance.self, payload).flatMap { $0.rgb == nil ? nil : $0 })
        case "composer": return .composer(decode(ConsoleComposer.State.self, payload))
        case "composerControls": return .controls(decode(ComposerControls.self, payload))
        case "hostedSurfaces": return .hosted(decode(ConsoleHostedGlass.Placement.self, payload))
        case "page": return .page(RenderedPage(body))
        case "nativePush": return .pushOwner(decode(PushOwner.self, payload))
        case "account":
            let id = body?["id"] as? String
            return .account(id.flatMap { $0.isEmpty ? nil : $0 }, body?["scope"] as? String, cleared: payload is NSNull)
        case "cloudHistory":
            guard body?["account"] != nil, let history = decode(History.self, payload),
                  history.chats.allSatisfy({ $0.id.account == history.account }),
                  Set(history.chats.map(\.id)).count == history.chats.count else { return .history(nil) }
            return .history(history)
        case "sidebar":
            let catalog = decode(ConsoleCatalog.self, payload)
            return .sidebar(catalog?.scope.isEmpty == false ? catalog : nil)
        case "workspaces":
            guard let state = decode(ConsoleWorkspaces.self, payload), state.account?.isEmpty == false,
                  state.scope?.isEmpty == false, state.projects.allSatisfy({ $0.id.account == state.account })
            else { return .workspaces(nil) }
            return .workspaces(state)
        case "presentation":
            return .presentation(decode(Presentation.self, payload).flatMap { $0.presentationId.isEmpty ? nil : $0 })
        default: return .panel
        }
    }
}
