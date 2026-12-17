/// The shared component retains the actions. Only the IDs in this editor's
/// current snapshot can be used, including by an already presented menu.
struct ComposerControls: Decodable {
    typealias Action = ConsoleSettings.Control

    struct Option: Decodable, Identifiable {
        let action: Action
        let selected: Bool
        let group, detail: String?
        var id: String { action.id }
    }

    struct Change: Decodable, Identifiable {
        let open, remove: Action
        let detail: String
        var id: String { open.id }
    }

    struct Destination: Decodable {
        let label, url: String
    }

    struct Approval: Decodable {
        let message, sending: Bool
        let summary: String
    }

    struct Item: Decodable, Identifiable {
        let approval: Approval?
        enum Kind: String, Decodable { case notice, completion, picker, button, git, chip }
        let kind: Kind
        let id, title: String
        let detail: String?
        let actions: [Action]?
        let options: [Option]?
        let links: [Destination]?
        let changes: [Change]?
        let image: Int?
        let open, remove: Action?
        let enabled: Bool?

        var symbol: String {
            switch id {
            case "model": "sparkles"
            case "reasoning": "lightbulb"
            case "approval": "checkmark.shield"
            case "followup": "arrow.turn.down.right"
            case "git": "arrow.triangle.branch"
            case "worktree": "folder"
            default: "paperclip"
            }
        }
    }

    let token, editorToken: String
    let items: [Item]
    var images: [String]?
}
