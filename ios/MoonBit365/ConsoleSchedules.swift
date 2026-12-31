import SwiftUI

struct ScheduleTitle: View {
    let title: String
    let source: ConsoleToolPage.Item
    let perform: (String) -> Void

    var body: some View {
        let options = source.options ?? []
        let selected = options.first(where: \.selected)
        let selectable = source.enabled == true && options.count > 1
        let label = VStack(spacing: 1) {
            Text(verbatim: title).font(.headline).lineLimit(1)
            HStack(spacing: 4) {
                Text(verbatim: selected?.label ?? source.title).lineLimit(1).truncationMode(.middle)
                if selectable { Image(systemName: "chevron.down").font(.caption2) }
            }
            .font(.caption).foregroundStyle(.secondary)
        }
        .dynamicTypeSize(...DynamicTypeSize.large)
        .frame(minHeight: 44).contentShape(Rectangle())
        Group {
            if selectable {
                Menu {
                    ConsoleOptionMenu(title: source.title, options: options, select: perform).picker.pickerStyle(.inline)
                } label: { label }
                .buttonStyle(.plain)
            } else {
                label.accessibilityElement(children: .combine)
            }
        }
        .accessibilityLabel(Text(verbatim: title + ", " + source.title))
        .accessibilityValue(Text(verbatim: selected?.label ?? ""))
        .accessibilityIdentifier("tool.source")
    }
}

struct ConsoleSchedules: View {
    let content: ConsoleToolForm
    let layout: ConsoleToolPage.Layout
    @State private var advanced = false

    private var notice: ConsoleToolPage.Item? { content.page.items.first { $0.kind == .notice } }

    var body: some View {
        VStack(spacing: 0) {
            if let notice {
                Text(verbatim: notice.title).font(.callout).foregroundStyle(.red)
                    .textSelection(.enabled).padding(.horizontal, 16).padding(.vertical, 8)
            }
            if let create = layout.newSchedule {
                if layout.groups.count == 1, let group = layout.groups.first, group.title == nil,
                   let empty = group.rows.first, empty.kind == .text {
                    emptyList(empty, create: create)
                } else {
                    plans(create)
                }
            } else {
                editor
            }
        }
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        .tint(Color(uiColor: .label))
    }

    private func emptyList(_ item: ConsoleToolPage.Item, create: ConsoleToolPage.Item) -> some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 20) {
                    Image(systemName: "clock.arrow.circlepath").font(.system(size: 48, weight: .light))
                        .foregroundStyle(.secondary).accessibilityHidden(true)
                    VStack(spacing: 6) {
                        Text(verbatim: item.title).font(.title3.weight(.semibold))
                        if let detail = item.detail { Text(verbatim: detail).font(.subheadline).foregroundStyle(.secondary) }
                    }
                    createButton(create)
                }
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24).padding(.vertical, 20).padding(.bottom, 48)
                .frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    @ViewBuilder private func createButton(_ item: ConsoleToolPage.Item) -> some View {
        if let id = item.id {
            Button { content.perform(id) } label: {
                Label { Text(verbatim: item.title) } icon: { Image(systemName: "plus") }
                    .frame(minHeight: 32)
            }
            .buttonStyle(ConsoleActionStyle(primary: true))
            .disabled(item.enabled == false).accessibilityIdentifier("tool." + id)
        }
    }

    private func plans(_ create: ConsoleToolPage.Item) -> some View {
        ConsoleForm {
            HStack {
                Text(verbatim: create.detail ?? "").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                createButton(create)
            }
            ForEach(Array(layout.groups.enumerated()), id: \.offset) { _, group in
                VStack(alignment: .leading, spacing: 8) {
                    if let title = group.title, let task = group.rows.first,
                       let edit = group.rows.first(where: { $0.id?.hasPrefix("edit:") == true }) {
                        DisclosureGroup {
                            Text(verbatim: task.title).textSelection(.enabled).consoleFormRow()
                            content.rows(Array(group.rows.dropFirst()))
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(verbatim: title).font(.headline)
                                Text(verbatim: task.detail ?? "").font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        .id(edit.id)
                    } else {
                        if let title = group.title { Text(verbatim: title).font(.headline).accessibilityAddTraits(.isHeader) }
                        content.rows(group.rows)
                    }
                }
                .consoleCard()
            }
        }
    }

    private var editor: some View {
        // Short forms end at the bottom. With the keyboard up, the actions scroll
        // after the fields instead of covering the timing controls.
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(Array(layout.groups.enumerated()), id: \.offset) { _, group in
                        if group.rows.contains(where: { $0.id == "timeout" }) {
                            advancedSettings(group)
                        } else {
                            VStack(alignment: .leading, spacing: 8) {
                                if let title = group.title {
                                    Text(verbatim: title).font(.subheadline).foregroundStyle(.secondary)
                                }
                                fields(group.rows).consoleGroup()
                            }
                        }
                    }
                    Spacer(minLength: 0)
                    saveButtons
                }
                .padding(16).frame(minHeight: geometry.size.height)
            }
            .scrollDismissesKeyboard(.interactively)
        }
    }

    private func advancedSettings(_ group: ConsoleToolPage.Group) -> some View {
        DisclosureGroup(isExpanded: $advanced) {
            fields(group.rows)
        } label: {
            HStack {
                Text(verbatim: group.title ?? "").layoutPriority(1)
                Spacer(minLength: 0)
                if !advanced {
                    Text(verbatim: summary(group.rows)).font(.footnote).foregroundStyle(.secondary)
                        .lineLimit(2).multilineTextAlignment(.trailing)
                }
            }
            .frame(minHeight: 48)
        }
        .padding(.horizontal, 16).padding(.vertical, 3).consoleGroup()
    }

    private func summary(_ items: [ConsoleToolPage.Item]) -> String {
        items.map { item in
            if item.input == "number" { return [item.title, item.value, item.detail].compactMap { $0 }.joined(separator: " ") }
            if let value = item.value, !value.isEmpty { return value }
            return item.detail ?? ""
        }.joined(separator: " · ")
    }

    private func fields(_ items: [ConsoleToolPage.Item]) -> some View {
        VStack(spacing: 0) {
            ForEach(items, id: \.id) { item in
                if item.id != items.first?.id { Divider().padding(.leading, 20) }
                if let id = item.id {
                    Group {
                        if id == "timing" {
                            ConsoleOptionMenu(title: item.title, options: item.options ?? [], select: content.perform)
                                .picker.pickerStyle(.segmented).padding(12)
                        } else if item.kind == .picker {
                            ConsoleOptionMenu(title: item.title, options: item.options ?? [], select: content.perform, isSetting: true)
                        } else {
                            ConsoleToolField(item: item, grouped: true) { content.edit(id, $0) }
                        }
                    }
                    .disabled(item.enabled == false).accessibilityIdentifier("tool." + id)
                }
            }
        }
    }

    private var saveButtons: some View {
        VStack(spacing: 10) {
            ForEach(layout.scheduleSaves, id: \.id) { item in
                if let id = item.id {
                    Button { content.perform(id) } label: {
                        HStack(spacing: 8) {
                            if id == "saveRun" { Image(systemName: "play") }
                            Text(verbatim: item.title)
                        }
                        .font(.body.weight(.medium)).frame(maxWidth: .infinity, minHeight: 36)
                        .foregroundStyle(id == "save" ? Color(uiColor: .systemBackground) : Color.primary)
                    }
                    .consoleButton(prominent: id == "save")
                    .disabled(item.enabled == false).accessibilityIdentifier("tool." + id)
                }
            }
        }
    }
}
