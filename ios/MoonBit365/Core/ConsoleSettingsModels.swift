struct ConsoleSettingsNavigation: Decodable {
    struct Section: Decodable, Identifiable {
        let id, label: String
    }
    let token, page: String
    let sections: [Section]
}

enum ConsoleSettings {
    struct Control: Decodable, Identifiable {
        enum Kind: String, Decodable { case button, link, destructive }
        let id, label: String
        let kind: Kind
        let enabled: Bool

        var danger: Bool { kind == .destructive }
        var disabled: Bool { !enabled }
    }
    struct Row: Decodable, Identifiable {
        struct Status: Decodable {
            enum Kind: String, Decodable { case status, success, error, code }
            let text: String
            let kind: Kind
        }
        let id, title: String
        let detail: String?
        let values: [String]?
        let statuses: [Status]
        let controls: [Control]
    }
}

struct ConsoleSettingsMCP: Decodable {
    struct Form: Decodable {
        let heading: String
        let refresh: ConsoleSettings.Control
        let rows: [ConsoleSettings.Row]
    }
    let token: String
    let form: Form
}
