import SwiftUI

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

enum ConsoleSettingsForm {
    case tool(MobileCommand.Control, ConsoleToolForm)
    case appearance(ConsoleSettingsAppearance)
    case devices(ConsoleSettingsDevices)
    case mcp(ConsoleSettingsMCP)

    var target: (domain: MobileCommand.Control, token: String) {
        switch self {
        case .tool(let domain, let form): (domain, form.page.token)
        case .appearance(let form): (.settingsAppearance, form.token)
        case .devices(let form): (.settingsDevices, form.token)
        case .mcp(let form): (.settingsMCP, form.token)
        }
    }
}

struct ConsoleSettingsScreen: View {
    let navigation: ConsoleSettingsNavigation
    var identity: ConsoleCatalog.Identity?
    let nativeForm: ConsoleSettingsForm?
    let navigate: (String) -> Void
    let performControl: (String) -> Void

    var showsWebContent: Bool { navigation.page != "overview" && nativeForm == nil }

    var devices: ConsoleSettingsDevices? {
        if case .devices(let value) = nativeForm { value } else { nil }
    }

    var mcp: ConsoleSettingsMCP? {
        if case .mcp(let value) = nativeForm { value } else { nil }
    }

    private enum Level: Hashable { case section }

    private var path: Binding<[Level]> {
        Binding(get: { navigation.page == "overview" ? [] : [.section] }, set: { newPath in
            if newPath.isEmpty && navigation.page != "overview" { navigate("back") }
        })
    }

    private let hostedBackground = Color(uiColor: .systemBackground)

    var body: some View {
        let title = navigation.sections.first { $0.id == navigation.page }?.label ?? String(localized: "Settings")
        NavigationStack(path: path) {
            settingsHome
                .navigationTitle("Settings")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { navigate("close") } label: { Label("Close", systemImage: "xmark") }
                            .accessibilityIdentifier("settings.close")
                    }
                }
                .navigationDestination(for: Level.self) { _ in
                    Group {
                        if showsWebContent {
                            if #available(iOS 26.0, *) {
                                Color.clear.toolbarBackground(.hidden, for: .navigationBar)
                            } else {
                                hostedBackground
                                    .toolbarBackground(hostedBackground, for: .navigationBar)
                                    .toolbarBackground(.visible, for: .navigationBar)
                            }
                        } else if case .tool(_, let content) = nativeForm {
                            content
                        } else if case .appearance(let appearance) = nativeForm {
                            ConsoleAppearanceForm(settings: appearance, select: performControl)
                        } else {
                            form
                        }
                    }
                    .navigationTitle(Text(verbatim: title))
                    .navigationBarTitleDisplayMode(.inline)
                }
        }
    }

    private var settingsHome: some View {
        ScrollView {
            VStack(spacing: 24) {
                if let account = navigation.sections.first(where: { $0.id == "general" }) {
                    sectionButton(account, account: true)
                        .consoleGlass(in: RoundedRectangle(cornerRadius: 23))
                }
                let others = navigation.sections.filter { $0.id != "general" }
                if !others.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(others) { section in
                            sectionButton(section, account: false)
                            if section.id != others.last?.id { Divider().padding(.leading, 56) }
                        }
                    }.consoleGlass(in: RoundedRectangle(cornerRadius: 23))
                }
            }
            .padding(16)
        }
        .background(Color(uiColor: .systemGroupedBackground))
    }

    private func sectionButton(_ section: ConsoleSettingsNavigation.Section, account: Bool) -> some View {
        Button { navigate(section.id) } label: {
            HStack(spacing: 12) {
                if account, let identity, !identity.login.isEmpty {
                    AccountAvatar(name: identity.login, url: identity.avatar)
                } else {
                    Image(systemName: symbol(for: section.id)).frame(width: 32)
                }
                Text(verbatim: section.label)
                Spacer(minLength: 8)
                if account, let identity, !identity.login.isEmpty {
                    Text(verbatim: identity.login).font(.subheadline).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.tail)
                }
                Image(systemName: "chevron.forward").font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary).accessibilityHidden(true)
            }
            .padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: 54).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityIdentifier("settings-tab-" + section.id)
    }

    private func symbol(for id: String) -> String {
        switch id {
        case "appearance": "paintpalette"
        case "engine": "cpu"
        case "connectors": "powerplug"
        case "remote": "server.rack"
        case "data": "archivebox"
        default: "gearshape"
        }
    }

    private var form: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                let sectionActions = mcp.map { [$0.form.refresh] } ?? devices?.actions ?? []
                if let title = mcp?.form.heading {
                    ViewThatFits(in: .horizontal) {
                        HStack {
                            Text(verbatim: title).font(.headline).fixedSize()
                            Spacer()
                            actions(sectionActions)
                        }
                        VStack(alignment: .leading) {
                            Text(verbatim: title).font(.headline)
                            actions(sectionActions)
                        }
                    }
                } else if !sectionActions.isEmpty {
                    ViewThatFits(in: .horizontal) {
                        HStack { actions(sectionActions) }
                        VStack(alignment: .leading) { actions(sectionActions) }
                    }
                }
                ForEach(mcp?.form.rows ?? devices?.rows ?? []) { row in
                    VStack(alignment: .leading, spacing: 9) {
                        Text(verbatim: row.title).font(.headline)
                        if let detail = row.detail, !detail.isEmpty {
                            Text(verbatim: detail).font(.subheadline).foregroundStyle(.secondary)
                        }
                        if let values = row.values {
                            ForEach(Array(values.enumerated()), id: \.offset) { _, value in
                                Text(verbatim: value)
                            }
                        }
                        ForEach(Array(row.statuses.enumerated()), id: \.offset) { _, status in
                            switch status.kind {
                            case .code:
                                Text(verbatim: status.text).font(.body.monospaced().weight(.medium))
                                    .textSelection(.enabled).accessibilityIdentifier("settings.mcp.code")
                            case .error, .success:
                                Label {
                                    Text(verbatim: status.text)
                                } icon: {
                                    Image(systemName: status.kind == .error ? "exclamationmark.circle" : "checkmark.circle")
                                }
                                .font(.subheadline).foregroundStyle(status.kind == .error ? Color.red : Color.green)
                            case .status:
                                Text(verbatim: status.text).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        if mcp != nil && !row.controls.isEmpty {
                            ViewThatFits(in: .horizontal) {
                                HStack { actions(row.controls) }.fixedSize(horizontal: true, vertical: false)
                                VStack(alignment: .leading) { actions(row.controls) }
                            }
                        } else {
                            actions(row.controls)
                        }
                    }
                    .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                    .consoleGlass(in: RoundedRectangle(cornerRadius: 20))
                }
                ForEach(Array((devices?.alerts ?? []).enumerated()), id: \.offset) { _, alert in
                    Text(verbatim: alert).foregroundStyle(.red)
                }
            }.padding(16)
        }
        .id(navigation.page)
        .background(Color(uiColor: .systemGroupedBackground))
    }

    @ViewBuilder private func actions(_ controls: [ConsoleSettings.Control]) -> some View {
        ForEach(controls) { control in
            Button(role: control.danger ? .destructive : nil) { performControl(control.id) } label: {
                HStack(spacing: 8) {
                    Text(verbatim: control.label)
                    if control.kind == .link { Image(systemName: "arrow.up.right").font(.caption) }
                }.padding(.horizontal, 4).frame(minHeight: 32)
                .foregroundStyle(control.danger ? Color.red : Color.primary)
            }
            .consoleButton(prominent: false).disabled(control.disabled)
        }
    }
}
