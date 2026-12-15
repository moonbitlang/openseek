import ImageIO
import SwiftUI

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

struct ComposerControlsView: View {
    typealias Item = ComposerControls.Item
    var panel: ComposerControls?
    var limit: CGFloat = 0
    var perform: (String, String) -> Void = { _, _ in }

    var body: some View {
        if let panel, !panel.items.isEmpty {
            Content(panel: panel, limit: limit, send: { [token = panel.token] id in perform(id, token) })
                .id(panel.editorToken)
        } else {
            Color.clear.frame(height: 0)
        }
    }

    private struct Content: View {
        let panel: ComposerControls
        let limit: CGFloat
        let send: (String) -> Void
        @State private var height: CGFloat = 44
        @State private var reviewing = false

        var body: some View {
            let chips = panel.items.filter { $0.kind == .chip }
            let toolbar = panel.items.filter { [.picker, .button, .git].contains($0.kind) }
            let rows = panel.items.filter { $0.kind == .notice || $0.kind == .completion }
            let completion = rows.first { $0.kind == .completion }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(rows) { item in
                            if item.kind == .completion {
                                suggestions(item)
                            } else if let approval = item.approval {
                                ApprovalCard(item: item, approval: approval, buttons: actions(item))
                            } else {
                                notice(item)
                            }
                        }
                        if !chips.isEmpty {
                            strip(chips) { chip($0) }
                        }
                        if !toolbar.isEmpty {
                            strip(toolbar) { tool($0) }
                        }
                    }
                    .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { height = $0 }
                }
                .scrollBounceBehavior(.basedOnSize, axes: .vertical)
                .frame(height: min(height, limit))
                .onChange(of: completion?.options?.first(where: \.selected)?.id) { _, selected in
                    if let selected { proxy.scrollTo(selected) }
                }
                .onChange(of: rows.map(\.id)) { _, ids in
                    if let first = ids.first { proxy.scrollTo(first, anchor: .top) }
                }
            }
            .font(.subheadline)
            .buttonStyle(.plain)
        }

        private func strip<Cell: View>(_ items: [Item], @ViewBuilder cell: @escaping (Item) -> Cell) -> some View {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(items) { item in cell(item) }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 2)
            }
            .fixedSize(horizontal: false, vertical: true)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        }

        private func actions(_ item: Item) -> some View {
            ViewThatFits(in: .horizontal) {
                HStack { buttons(item) }
                VStack(alignment: .leading) { buttons(item) }
            }
        }

        @ViewBuilder private func buttons(_ item: Item) -> some View {
            ForEach(item.actions ?? []) { action in
                Button(role: action.danger ? .destructive : nil) { send(action.id) } label: {
                    Text(action.label).fixedSize(horizontal: false, vertical: true)
                }
                .consoleButton(prominent: action.id == "allow")
                .disabled(action.disabled)
                .accessibilityIdentifier("composer." + action.id)
            }
        }

        private func notice(_ item: Item) -> some View {
            VStack(alignment: .leading, spacing: 6) {
                if !item.title.isEmpty {
                    Text(item.title).fontWeight(.medium)
                        .foregroundStyle(item.id == "imageError" ? Color.red : .primary)
                }
                if let detail = item.detail, !detail.isEmpty {
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                if item.actions?.isEmpty == false { actions(item) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Color.secondary.opacity(0.09), in: RoundedRectangle(cornerRadius: 16))
            .padding(.horizontal, 12)
            .accessibilityIdentifier("composer." + item.id)
        }

        private func suggestions(_ item: Item) -> some View {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(item.title).font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                    Spacer()
                    actions(item)
                }
                .padding(.horizontal, 10)
                if let options = item.options, !options.isEmpty {
                    ForEach(options) { option in
                        Button { send(option.id) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(option.action.label).fontWeight(.medium)
                                if let detail = option.detail, !detail.isEmpty {
                                    Text(detail).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                                }
                            }
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .padding(.horizontal, 10)
                            .contentShape(Rectangle())
                            .background(Color.accentColor.opacity(option.selected ? 0.1 : 0), in: RoundedRectangle(cornerRadius: 10))
                        }
                        .accessibilityIdentifier("composer." + option.id)
                        .accessibilityAddTraits(option.selected ? .isSelected : [])
                    }
                } else {
                    Text(item.detail ?? "").foregroundStyle(.secondary).padding(10)
                }
            }
            .padding(4)
            .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 16))
            .padding(.horizontal, 12)
        }

        private func chip(_ item: Item) -> some View {
            HStack(spacing: 4) {
                if let index = item.image, let images = panel.images, images.indices.contains(index) {
                    ComposerThumbnail(source: images[index])
                        .frame(width: 40, height: 40)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .accessibilityLabel(item.title)
                } else if let changes = item.changes {
                    Button { reviewing = true } label: { chipLabel(item) }
                        .sheet(isPresented: $reviewing) {
                            NavigationStack {
                                List(changes) { change in
                                    VStack(alignment: .leading, spacing: 10) {
                                        Button(change.open.label) {
                                            reviewing = false
                                            send(change.open.id)
                                        }
                                        Text(change.detail).font(.system(.footnote, design: .monospaced))
                                            .textSelection(.enabled)
                                        Button(change.remove.label, role: .destructive) {
                                            send(change.remove.id)
                                        }
                                        .disabled(change.remove.disabled)
                                    }
                                    .buttonStyle(.borderless)
                                }
                                .navigationTitle(item.title)
                                .navigationBarTitleDisplayMode(.inline)
                                .toolbar {
                                    ToolbarItem(placement: .confirmationAction) {
                                        Button("Close") { reviewing = false }
                                    }
                                }
                            }
                            .presentationDetents([.medium, .large])
                        }
                } else if let open = item.open {
                    Button { send(open.id) } label: { chipLabel(item) }
                        .disabled(open.disabled)
                        .accessibilityIdentifier("composer." + open.id)
                } else {
                    chipLabel(item)
                }
                if let remove = item.remove {
                    Button { send(remove.id) } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                            .frame(width: 32, height: 40).contentShape(Rectangle())
                    }
                    .accessibilityLabel(remove.label)
                    .accessibilityIdentifier("composer." + remove.id)
                    .disabled(remove.disabled)
                }
            }
            .padding(.leading, item.image == nil ? 10 : 2)
            .padding(.trailing, 2)
            .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
        }

        private func chipLabel(_ item: Item) -> some View {
            Text(item.title).lineLimit(1).truncationMode(.middle).frame(maxWidth: 180, minHeight: 40, alignment: .leading)
        }

        @ViewBuilder private func tool(_ item: Item) -> some View {
            if item.kind == .button {
                Button { send(item.id) } label: { pill(item, title: item.title, menu: false) }
                    .disabled(item.enabled != true)
                    .accessibilityHint(item.detail ?? "")
                    .accessibilityIdentifier("composer." + item.id)
            } else {
                let options = item.options ?? []
                let selected = options.first(where: \.selected)?.action.label ?? item.title
                Menu {
                    if item.kind == .git {
                        Text(item.detail ?? "")
                        ForEach(item.links ?? [], id: \.url) { link in
                            if let url = URL(string: link.url), ["https", "http"].contains(url.scheme?.lowercased()) {
                                Link(link.label, destination: url)
                            }
                        }
                    } else {
                        ForEach(options) { option in
                            Button { send(option.id) } label: {
                                if option.selected {
                                    Label(option.action.label, systemImage: "checkmark")
                                } else {
                                    Text(option.action.label)
                                }
                                if let subtitle = option.detail ?? option.group, !subtitle.isEmpty, subtitle != item.title {
                                    Text(subtitle)
                                }
                            }
                            .disabled(option.action.disabled)
                        }
                    }
                } label: { pill(item, title: selected, menu: true) }
                .menuOrder(.fixed)
                .disabled(item.enabled == false || (item.kind == .picker && options.isEmpty))
                .accessibilityLabel(item.title)
                .accessibilityValue(selected)
                .accessibilityHint(item.detail ?? "")
                .accessibilityIdentifier("composer." + item.id)
            }
        }

        private func pill(_ item: Item, title: String, menu: Bool) -> some View {
            HStack(spacing: 5) {
                Image(systemName: item.symbol)
                Text(title).lineLimit(1).truncationMode(.middle).frame(maxWidth: 180)
                if menu { Image(systemName: "chevron.down").font(.caption2) }
            }
            .font(.footnote.weight(.medium))
            .padding(.horizontal, 11)
            .frame(minHeight: 35)
            .consoleGlass(in: Capsule(), interactive: item.enabled != false)
        }
    }
}

private struct ComposerThumbnail: View {
    let source: String
    @State private var thumbnail: CGImage?

    var body: some View {
        Group {
            if let thumbnail {
                Image(decorative: thumbnail, scale: 1).resizable().scaledToFill()
            } else {
                Image(systemName: "photo")
            }
        }
        .task(id: source) {
            thumbnail = nil
            let image = await Task.detached(priority: .userInitiated) { [source] in
                Self.decode(source)
            }.value
            if !Task.isCancelled { thumbnail = image }
        }
    }

    nonisolated private static func decode(_ source: String) -> CGImage? {
        guard source.hasPrefix("data:image/"), let comma = source.firstIndex(of: ","),
              let data = Data(base64Encoded: String(source[source.index(after: comma)...])),
              let image = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 144,
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(image, 0, options as CFDictionary)
    }
}

private struct ApprovalCard<Actions: View>: View {
    let item: ComposerControls.Item
    let approval: ComposerControls.Approval
    let buttons: Actions
    @State private var reviewing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { reviewing = true } label: {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: approval.message ? "paperplane.fill" : "checkmark.shield.fill")
                        .font(.title3).foregroundStyle(.tint)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(item.title).fontWeight(.semibold).lineLimit(2)
                        detail.lineLimit(3).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .accessibilityIdentifier("approval.review")
            if approval.sending { ProgressView() } else { buttons }
        }
        .padding(14)
        .consoleGlass(in: RoundedRectangle(cornerRadius: 20))
        .padding(.horizontal, 12)
        .accessibilityHidden(reviewing)
        .sheet(isPresented: $reviewing) {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        Text(item.title).font(.headline)
                        if approval.message && !approval.summary.isEmpty {
                            Text(approval.summary).font(.subheadline).foregroundStyle(.secondary)
                        }
                        detail
                    }
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                }
                .safeAreaInset(edge: .bottom) {
                    HStack {
                        if approval.sending { ProgressView() } else { buttons }
                    }
                    .padding().frame(maxWidth: .infinity).background(.bar)
                }
                .navigationTitle("Review request").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Done") { reviewing = false } }
            }
            .presentationDetents([.medium, .large])
        }
    }

    @ViewBuilder private var detail: some View {
        if let body = item.detail, !body.isEmpty {
            Text(verbatim: body).font(approval.message ? .body : .footnote.monospaced())
        }
    }
}
