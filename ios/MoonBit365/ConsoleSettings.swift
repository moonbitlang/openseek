import SwiftUI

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

    private let hostedBackground = Color(uiColor: .systemGroupedBackground)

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
                            hostedBackground.ignoresSafeArea()
                                .toolbarBackground(hostedBackground, for: .navigationBar)
                                .toolbarBackground(.visible, for: .navigationBar)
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
        ConsoleForm(spacing: 32) {
            if let account = navigation.sections.first(where: { $0.id == "general" }) {
                sectionButton(account, account: true).consoleGroup()
            }
            let others = navigation.sections.filter { $0.id != "general" }
            if !others.isEmpty {
                ConsoleRows(items: others, inset: 52) { section in
                    sectionButton(section, account: false)
                }
            }
        }
    }

    private func sectionButton(_ section: ConsoleSettingsNavigation.Section, account: Bool) -> some View {
        Button { navigate(section.id) } label: {
            HStack(spacing: 12) {
                if account, let identity, !identity.login.isEmpty {
                    AccountAvatar(name: identity.login, url: identity.avatar)
                } else {
                    Image(systemName: symbol(for: section.id)).font(.title3).frame(width: 20)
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
            .consoleSettingRow()
        }
        .buttonStyle(.plain).accessibilityIdentifier("settings-tab-" + section.id)
    }

    private func symbol(for id: String) -> String {
        switch id {
        case "appearance": "paintpalette"
        case "engine": "cpu"
        case "connectors": "powerplug"
        case "remote": "desktopcomputer"
        case "data": "archivebox"
        default: "gearshape"
        }
    }

    private var form: some View {
        ConsoleForm(spacing: 24) {
            if let add = devices?.add {
                Button { performControl(add.id) } label: {
                    Label(add.label, systemImage: "plus").consoleSettingRow()
                }
                .buttonStyle(.plain).disabled(!add.enabled).consoleGroup()
            }
            let rows = mcp?.form.rows ?? devices?.rows ?? []
            if !rows.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    if let heading = mcp?.form.heading {
                        Text(verbatim: heading).consoleFootnote().accessibilityAddTraits(.isHeader)
                    }
                    ConsoleRows(items: rows) { row in
                        ConsoleSettingsRow(row: row, performControl: performControl)
                    }
                }
            }
            ForEach(Array((devices?.alerts ?? []).enumerated()), id: \.offset) { _, alert in
                Text(verbatim: alert).foregroundStyle(.red)
            }
        }
        .id(navigation.page)
        .toolbar {
            if let refresh = mcp?.form.refresh ?? devices?.refresh.control() {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { performControl(refresh.id) } label: {
                        Label(refresh.label, systemImage: "arrow.clockwise")
                    }.disabled(refresh.disabled)
                }
            }
        }
    }
}

struct ConsoleSettingsRow: View {
    let row: ConsoleSettings.Row
    var linkDestination: URL?
    let performControl: (String) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let vertical = typeSize.isAccessibilitySize || row.controls.count > 1
        let layout = vertical ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))
        layout {
            description.frame(maxWidth: .infinity, alignment: .leading)
            if !row.controls.isEmpty {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { actions }.fixedSize()
                    VStack(alignment: .leading) { actions }
                }
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
    }

    private var description: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: row.title)
            if let detail = row.detail, !detail.isEmpty {
                Text(verbatim: detail).font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(Array((row.values ?? []).enumerated()), id: \.offset) { _, value in
                Text(verbatim: value).font(.footnote).foregroundStyle(.secondary)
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
                    .font(.footnote).foregroundStyle(status.kind == .error ? Color.red : Color.green)
                case .status:
                    Text(verbatim: status.text).font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var actions: some View {
        ForEach(row.controls) { control in
            let label = HStack(spacing: 6) {
                Text(verbatim: control.label).multilineTextAlignment(.center)
                if control.kind == .link { Image(systemName: "arrow.up.right").font(.caption) }
            }
            Group {
                if control.kind == .link, let linkDestination {
                    Link(destination: linkDestination) { label }
                } else {
                    Button(role: control.danger ? .destructive : nil) { performControl(control.id) } label: { label }
                }
            }
            .buttonStyle(ConsoleActionStyle(primary: control.id.hasPrefix("connect:") || control.kind == .link))
            .disabled(control.disabled)
            .accessibilityIdentifier("tool." + control.id)
        }
    }
}
