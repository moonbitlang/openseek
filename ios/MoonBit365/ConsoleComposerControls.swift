import ImageIO
import SwiftUI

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
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(rows) { item in
                            if item.kind == .completion {
                                suggestions(item)
                            } else if let approval = item.approval {
                                ApprovalCard(item: item, approval: approval, send: send)
                            } else {
                                notice(item)
                            }
                        }
                        if !chips.isEmpty {
                            strip {
                                HStack(spacing: 8) { ForEach(chips) { chip($0) } }
                                    .consoleGlassGroup()
                            }
                        }
                        if !toolbar.isEmpty {
                            strip {
                                HStack(spacing: 0) { ForEach(toolbar) { tool($0) } }
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.vertical, 6)
                    .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { height = $0 }
                }
                .scrollBounceBehavior(.basedOnSize, axes: .vertical)
                .scrollClipDisabled(height <= limit)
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

        private func strip<Cells: View>(@ViewBuilder cells: () -> Cells) -> some View {
            ScrollView(.horizontal, showsIndicators: false) {
                cells()
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 12)
            }
            .scrollClipDisabled()
            .fixedSize(horizontal: false, vertical: true)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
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
                if item.actions?.isEmpty == false { ComposerActions(item: item, send: send) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .consoleGlass(in: RoundedRectangle(cornerRadius: 20))
            .padding(.horizontal, 12)
            .accessibilityIdentifier("composer." + item.id)
        }

        private func suggestions(_ item: Item) -> some View {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(item.title).font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                    Spacer()
                    ComposerActions(item: item, send: send)
                }
                .padding(.horizontal, 10)
                if let options = item.options, !options.isEmpty {
                    ForEach(options) { option in
                        Button { send(option.id) } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(option.action.label).fontWeight(.medium)
                                    if let detail = option.detail, !detail.isEmpty {
                                        Text(detail).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                                    }
                                }
                                Spacer()
                                if option.selected {
                                    Image(systemName: "checkmark").accessibilityHidden(true)
                                }
                            }
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .padding(.horizontal, 10)
                            .contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("composer." + option.id)
                        .accessibilityAddTraits(option.selected ? .isSelected : [])
                    }
                } else {
                    Text(item.detail ?? "").foregroundStyle(.secondary).padding(10)
                }
            }
            .padding(6)
            .consoleGlass(in: RoundedRectangle(cornerRadius: 20))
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
                                ConsoleForm {
                                    ForEach(changes) { change in
                                        VStack(alignment: .leading, spacing: 10) {
                                            Button(change.open.label) {
                                                reviewing = false
                                                send(change.open.id)
                                            }
                                            .disabled(change.open.disabled)
                                            Text(change.detail).font(.footnote.monospaced())
                                                .textSelection(.enabled)
                                            Button(change.remove.label, role: .destructive) {
                                                send(change.remove.id)
                                            }
                                            .disabled(change.remove.disabled)
                                        }
                                        .consoleButton(prominent: false)
                                        .controlSize(.large)
                                        .consoleFormRow()
                                    }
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
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel(remove.label)
                    .accessibilityIdentifier("composer." + remove.id)
                    .disabled(remove.disabled)
                }
            }
            .frame(minHeight: 44)
            .padding(.leading, item.image == nil ? 14 : 2)
            .padding(.trailing, item.remove == nil ? 14 : 2)
            .consoleGlass(in: Capsule())
        }

        private func chipLabel(_ item: Item) -> some View {
            Text(item.title).lineLimit(1).truncationMode(.middle)
                .frame(minWidth: 44, maxWidth: 180, minHeight: 44, alignment: .leading)
                .fixedSize(horizontal: true, vertical: false).contentShape(Rectangle())
        }

        @ViewBuilder private func tool(_ item: Item) -> some View {
            if item.kind == .button {
                Button { send(item.id) } label: { toolLabel(item, title: item.title, menu: false) }
                    .disabled(item.enabled != true)
                    .accessibilityHint(item.detail ?? "")
                    .accessibilityIdentifier("composer." + item.id)
            } else {
                let options = item.options ?? []
                let enabled = item.enabled != false && (item.kind != .picker || !options.isEmpty)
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
                } label: { toolLabel(item, title: selected, menu: true) }
                .menuOrder(.fixed)
                .disabled(!enabled)
                .accessibilityLabel(item.title)
                .accessibilityValue(selected)
                .accessibilityHint(item.detail ?? "")
                .accessibilityIdentifier("composer." + item.id)
            }
        }

        private func toolLabel(_ item: Item, title: String, menu: Bool) -> some View {
            HStack(spacing: 5) {
                if item.kind != .picker { Image(systemName: item.symbol) }
                Text(title).lineLimit(1).truncationMode(.middle).frame(maxWidth: 180)
                    .fixedSize(horizontal: true, vertical: false)
                if menu && item.kind != .picker { Image(systemName: "chevron.down").font(.caption2) }
            }
            .font(.footnote)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 10)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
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

private struct ComposerActions: View {
    let item: ComposerControls.Item
    let send: (String) -> Void
    var onGlass = true

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack { buttons }.fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading) { buttons }
        }
        .buttonBorderShape(.capsule)
        .controlSize(.large)
    }

    private var buttons: some View {
        ForEach(item.actions ?? []) { action in
            Button(role: action.danger ? .destructive : nil) { send(action.id) } label: {
                Text(action.label).fixedSize(horizontal: false, vertical: true)
                    .foregroundColor(action.danger ? .red : nil)
                    .frame(minWidth: 44, minHeight: onGlass ? 44 : nil)
                    .contentShape(Rectangle())
            }
            .consoleButton(prominent: action.id == "allow", onGlass: onGlass)
            .disabled(action.disabled)
            .accessibilityIdentifier("composer." + action.id)
        }
    }
}

private struct ApprovalCard: View {
    let item: ComposerControls.Item
    let approval: ComposerControls.Approval
    let send: (String) -> Void
    @State private var reviewing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { reviewing = true } label: {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: approval.message ? "paperplane" : "checkmark.shield")
                        .font(.title3)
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
            if approval.sending { ProgressView() } else { ComposerActions(item: item, send: send) }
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
                .consoleBar(edge: .bottom) {
                    Group {
                        if approval.sending { ProgressView() } else { ComposerActions(item: item, send: send, onGlass: false) }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 8).frame(maxWidth: .infinity)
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
