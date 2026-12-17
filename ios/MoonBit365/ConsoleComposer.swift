import SwiftUI
import UIKit
import UniformTypeIdentifiers
import WebKit

enum ComposerInput {
    enum Key: String {
        case enter = "Enter", tab = "Tab", escape = "Escape", up = "ArrowUp", down = "ArrowDown"
    }

    struct Draft {
        let text: String
        let revision: Int
        var payload: [String: Any] { ["text": text, "revision": revision] }
    }

    case edit(Draft)
    case key(Key, Draft)
    case activate(ConsoleComposer.Action, Draft)
    case control(String, snapshot: String, Draft)
    case paste(ComposerAttachment)
    case pickFile(ComposerAttachment, batch: String, last: Bool)
    case discardFiles(batch: String)

    var wire: (action: String, data: [String: Any]) {
        switch self {
        case let .edit(draft): return ("edit", draft.payload)
        case let .key(key, draft):
            var data = draft.payload
            data["key"] = key.rawValue
            return ("key", data)
        case let .control(id, snapshot, draft):
            var data = draft.payload
            data["snapshot"] = snapshot
            data["id"] = id
            return ("control", data)
        case let .activate(action, draft):
            var data = draft.payload
            data["intent"] = action.intent
            return (action.id, data)
        case let .paste(file): return ("paste", file.payload)
        case let .pickFile(file, batch, last):
            return ("pickFile", ["batch": batch, "file": file.payload, "last": last])
        case let .discardFiles(batch): return ("discardFiles", ["batch": batch])
        }
    }
}

/// The chat's editing row. Its intrinsic height and the keyboard layout guide
/// determine the space left for the transcript.
@MainActor final class ConsoleComposer: UIView, UITextViewDelegate, UITextPasteDelegate {
    struct Action: Decodable {
        let id, intent, label: String
        let enabled: Bool
    }
    struct State: Decodable {
        let token, text, placeholder: String
        let revision: Int
        let disabled, covered, sending, completion, history, prediction, goal: Bool
        let actions: [Action]
        let attachments: ComposerAttachmentPolicy?
    }

    weak var shell: ConsoleMobileShell?
    weak var web: WKWebView?
    weak var viewport: UIView?
    let accessories = UIHostingController(rootView: ComposerControlsView())
    private(set) var controls: ComposerControls?
    let editor = ComposerTextView()
    let attachmentPicker = ConsoleAttachmentPicker()
    private let placeholder = UILabel()
    private let row = UIStackView()
    private(set) var buttons: [String: UIButton] = [:]
    private var editorHeight: NSLayoutConstraint!
    private(set) var state: State?
    private var revision = 0
    private var revisionText = ""
    private var readingAttachments = 0

    init() {
        super.init(frame: .zero)
        isHidden = true
        translatesAutoresizingMaskIntoConstraints = false
        accessories.safeAreaRegions = []
        accessories.sizingOptions = .intrinsicContentSize
        accessories.view.backgroundColor = .clear
        accessories.view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(accessories.view)
        let surface: UIVisualEffectView
        if #available(iOS 26.0, *) {
            surface = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
            surface.cornerConfiguration = .uniformCorners(radius: 24)
        } else {
            surface = UIVisualEffectView(effect: UIBlurEffect(style: .regular))
            surface.layer.cornerRadius = 24
            surface.layer.cornerCurve = .continuous
            surface.clipsToBounds = true
        }
        surface.translatesAutoresizingMaskIntoConstraints = false
        addSubview(surface)
        row.alignment = .bottom
        row.translatesAutoresizingMaskIntoConstraints = false
        surface.contentView.addSubview(row)
        func button(_ id: String, _ symbol: String, size: CGFloat) {
            let control = UIButton(type: .system)
            let image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: size, weight: .medium))
            control.setImage(image, for: .normal)
            control.tintColor = .label
            control.accessibilityIdentifier = "composer." + id
            control.isHidden = true
            control.addAction(UIAction { [weak self] _ in self?.activate(id) }, for: .primaryActionTriggered)
            row.addArrangedSubview(control)
            let width = control.widthAnchor.constraint(equalToConstant: 44)
            width.priority = UILayoutPriority(999)
            width.isActive = true
            control.heightAnchor.constraint(equalToConstant: 44).isActive = true
            buttons[id] = control
        }
        button("attach", "plus", size: 20)
        editor.font = .preferredFont(forTextStyle: .body)
        editor.adjustsFontForContentSizeCategory = true
        editor.backgroundColor = .clear
        editor.accessibilityIdentifier = "composer.editor"
        editor.returnKeyType = .send
        editor.textContainer.lineFragmentPadding = 0
        editor.delegate = self
        editor.pasteDelegate = self
        editor.onKey = { [weak self] key in self?.key(key) }
        editor.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        row.addArrangedSubview(editor)
        button("dismissKeyboard", "keyboard.chevron.compact.down", size: 18)
        buttons["dismissKeyboard"]?.accessibilityLabel = String(localized: "Dismiss keyboard")
        buttons["dismissKeyboard"]?.tintColor = .secondaryLabel
        button("stop", "stop.circle.fill", size: 30)
        button("send", "arrow.up.circle.fill", size: 30)
        button("goal", "checkmark.circle.fill", size: 30)

        placeholder.isAccessibilityElement = false
        placeholder.isUserInteractionEnabled = false
        placeholder.textColor = .placeholderText
        placeholder.adjustsFontForContentSizeCategory = true
        placeholder.lineBreakMode = .byTruncatingTail
        placeholder.translatesAutoresizingMaskIntoConstraints = false
        placeholder.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        surface.contentView.addSubview(placeholder)
        editorHeight = editor.heightAnchor.constraint(equalToConstant: 44)
        NSLayoutConstraint.activate([
            accessories.view.topAnchor.constraint(equalTo: topAnchor),
            accessories.view.leadingAnchor.constraint(equalTo: leadingAnchor),
            accessories.view.trailingAnchor.constraint(equalTo: trailingAnchor),
            surface.topAnchor.constraint(equalTo: accessories.view.bottomAnchor, constant: 4),
            surface.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            surface.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            surface.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            row.topAnchor.constraint(equalTo: surface.contentView.topAnchor, constant: 2),
            row.bottomAnchor.constraint(equalTo: surface.contentView.bottomAnchor, constant: -2),
            row.leadingAnchor.constraint(equalTo: surface.contentView.leadingAnchor, constant: 4),
            row.trailingAnchor.constraint(equalTo: surface.contentView.trailingAnchor, constant: -4),
            editorHeight,
            placeholder.leadingAnchor.constraint(equalTo: editor.leadingAnchor, constant: 8),
            placeholder.trailingAnchor.constraint(lessThanOrEqualTo: editor.trailingAnchor, constant: -6),
            placeholder.centerYAnchor.constraint(equalTo: editor.centerYAnchor),
        ])
        editor.registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { [weak self] (_: UITextView, _) in
            self?.setNeedsLayout()
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    func setAppearance(_ style: UIUserInterfaceStyle) {
        guard overrideUserInterfaceStyle != style else { return }
        overrideUserInterfaceStyle = style
        switch style {
        case .dark: editor.keyboardAppearance = .dark
        case .light: editor.keyboardAppearance = .light
        default: editor.keyboardAppearance = .default
        }
        if editor.isFirstResponder { editor.reloadInputViews() }
    }

    func apply(_ next: State?) {
        let changedOwner = next?.token != state?.token
        let configureAttachments = changedOwner || next?.attachments != state?.attachments
        let startedSending = next?.sending == true && state?.sending != true
        if changedOwner {
            state = nil
            editor.resignFirstResponder()
            editor.undoManager?.removeAllActions()
            revision = next?.revision ?? 0
            revisionText = next?.text ?? ""
            readingAttachments = 0
        }
        state = next
        isHidden = next == nil || next?.covered == true
        if changedOwner || isHidden { applyControls(nil) }
        if configureAttachments, let button = buttons["attach"] {
            if let next, next.attachments?.allowsImages == true {
                let token = next.token
                button.menu = attachmentPicker.menu { [weak self] source in self?.chooseAttachment(source, token: token) }
                button.preferredMenuElementOrder = .fixed
                button.showsMenuAsPrimaryAction = true
            } else {
                button.menu = nil
                button.showsMenuAsPrimaryAction = false
            }
        }
        guard let next else {
            editor.text = ""
            return
        }
        editor.isEditable = !next.disabled
        if next.disabled || next.covered || startedSending { editor.resignFirstResponder() }
        // Echoes can arrive several keystrokes behind UIKit. Leave selection,
        // marked text and undo intact when the shared draft already agrees.
        if changedOwner || (next.revision >= revision && next.text != editor.text && editor.markedTextRange == nil) {
            revisionText = next.text
            editor.text = next.text
            editor.selectedRange = NSRange(location: next.text.utf16.count, length: 0)
        }
        editor.completion = next.completion
        editor.history = next.history
        editor.prediction = next.prediction
        editor.editingGoal = next.goal
        for (id, button) in buttons where id != "dismissKeyboard" {
            let action = next.actions.first { $0.id == id }
            button.isHidden = action == nil
            button.accessibilityLabel = action?.label
        }
        updateEnabledActions()
        let acceptsFiles = next.actions.contains { $0.id == "attach" && $0.enabled }
        let documents = next.attachments?.types.filter { !$0.conforms(to: .image) } ?? []
        let types = [.plainText] + (acceptsFiles ? [.image] + documents : [])
        let identifiers = types.map(\.identifier)
        if editor.pasteConfiguration?.acceptableTypeIdentifiers != identifiers {
            editor.pasteConfiguration = UIPasteConfiguration(acceptableTypeIdentifiers: identifiers)
        }
        updateTextLayout()
    }

    func applyControls(_ next: ComposerControls?) {
        if var next {
            guard !isHidden, state?.token == next.editorToken else { return }
            if next.images == nil { next.images = controls?.images }
            controls = next
        } else {
            controls = nil
        }
        accessories.rootView = ComposerControlsView(panel: controls, limit: accessoryLimit) { [weak self] id, snapshot in
            self?.activateControl(id, snapshot: snapshot)
        }
    }

    func activateControl(_ id: String, snapshot: String) {
        guard !isHidden, let state, controls?.token == snapshot else { return }
        editor.unmarkText()
        call(state.token, .control(id, snapshot: snapshot, draft()))
    }

    private var accessoryLimit: CGFloat {
        max(44, min(300, floor((viewport?.bounds.height ?? 600) * 0.42)))
    }

    func revealEnd(token: String) {
        guard state?.token == token, !isHidden, editor.isEditable else { return }
        editor.becomeFirstResponder()
        editor.selectedRange = NSRange(location: editor.text.utf16.count, length: 0)
        editor.scrollRangeToVisible(editor.selectedRange)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateTextLayout()
    }

    func updateTextLayout() {
        guard let state, let font = editor.font else { return }
        if accessories.rootView.limit != accessoryLimit {
            accessories.rootView.limit = accessoryLimit
        }
        let pending = state.sending && !editor.isFirstResponder
        placeholder.font = font
        placeholder.text = state.placeholder
        placeholder.isHidden = !pending && !editor.text.isEmpty
        editor.textColor = pending ? .clear : state.disabled ? .secondaryLabel : .label
        editor.accessibilityLabel = state.placeholder
        let inset = max(4, (44 - font.lineHeight) / 2)
        let padding = UIEdgeInsets(top: inset, left: 8, bottom: inset, right: 6)
        if editor.textContainerInset != padding { editor.textContainerInset = padding }
        guard editor.bounds.width > 0 else { return }
        let oneLine = ceil(font.lineHeight + 2 * inset)
        let limit = max(oneLine, min(ceil(5 * font.lineHeight + 2 * inset), (viewport?.bounds.height ?? 600) / 3))
        let fit = editor.sizeThatFits(CGSize(width: editor.bounds.width, height: .greatestFiniteMagnitude)).height
        let height = pending ? oneLine : max(oneLine, min(limit, ceil(fit)))
        if editorHeight.constant != height { editorHeight.constant = height }
    }

    func textViewDidBeginEditing(_ textView: UITextView) {
        buttons["dismissKeyboard"]?.isHidden = false
        updateTextLayout()
    }
    func textViewDidEndEditing(_ textView: UITextView) {
        buttons["dismissKeyboard"]?.isHidden = true
        updateTextLayout()
    }
    func textViewDidChange(_ textView: UITextView) {
        guard let state, editor.text != revisionText else { return }
        call(state.token, .edit(draft()))
        updateTextLayout()
    }

    // IME confirmation may change the text before the delegate delivers its edit.
    // Capture the same revision in the action that uses the final text.
    private func draft() -> ComposerInput.Draft {
        let text = editor.text ?? ""
        if text != revisionText {
            revisionText = text
            revision += 1
        }
        return .init(text: text, revision: revision)
    }

    private func activate(_ id: String) {
        if id == "dismissKeyboard" { editor.resignFirstResponder(); return }
        guard let state, buttons[id]?.isEnabled == true, let action = state.actions.first(where: { $0.id == id }) else { return }
        if id == "attach" {
            if state.attachments?.allowsImages == false { chooseAttachment(.files, token: state.token) }
            return
        }
        editor.unmarkText()
        call(state.token, .activate(action, draft()))
    }

    private func chooseAttachment(_ source: ConsoleAttachmentPicker.Source, token: String) {
        guard let state, state.token == token, !isHidden, let policy = state.attachments,
              source == .files || policy.allowsImages,
              let button = buttons["attach"], !button.isHidden, button.isEnabled else { return }
        attachmentPicker.present(source, policy: policy, from: button) { [weak self] files in
            guard let self, self.acceptsAttachments(token, policy) else { return }
            self.readingAttachments += 1
            self.updateEnabledActions()
            Task { await self.attach(files, token: token, policy: policy) }
        }
    }

    private func acceptsAttachments(_ token: String, _ policy: ComposerAttachmentPolicy) -> Bool {
        guard let state, state.token == token, !isHidden, state.attachments == policy else { return false }
        return state.actions.contains { $0.id == "attach" && $0.enabled }
    }

    private func attach(_ files: [ComposerPickedFile], token: String, policy: ComposerAttachmentPolicy) async {
        let batch = UUID().uuidString
        var partial = false
        defer {
            if partial { call(token, .discardFiles(batch: batch)) }
            finishedReading(token)
        }
        do {
            for (index, file) in files.enumerated() {
                guard acceptsAttachments(token, policy) else { return }
                let payload = try await file.payload(for: policy)
                guard acceptsAttachments(token, policy) else { return }
                let last = index == files.count - 1
                let input: ComposerInput
                if case .paste = file {
                    input = .paste(payload)
                } else {
                    input = .pickFile(payload, batch: batch, last: last)
                    partial = true
                }
                let accepted = await withCheckedContinuation { continuation in
                    call(token, input) { continuation.resume(returning: $0) }
                }
                guard accepted else { return }
                partial = !last
            }
        } catch {
            guard acceptsAttachments(token, policy) else { return }
            showAttachmentError(error)
        }
    }

    private func showAttachmentError(_ error: Error) {
        let alert = UIAlertController(title: String(localized: "Couldn’t attach files"), message: error.localizedDescription, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
        attachmentPicker.presenter?.present(alert, animated: true)
    }

    private func key(_ key: ComposerInput.Key) {
        guard let state, editor.markedTextRange == nil, key != .enter || state.completion || readingAttachments == 0 else { return }
        call(state.token, .key(key, draft()))
    }

    private func updateEnabledActions() {
        for action in state?.actions ?? [] {
            buttons[action.id]?.isEnabled = action.enabled && (action.id != "send" || readingAttachments == 0)
        }
    }

    private func finishedReading(_ token: String) {
        guard state?.token == token else { return }
        readingAttachments -= 1
        updateEnabledActions()
    }

    private func call(_ token: String, _ input: ComposerInput,
                      completion: (@MainActor @Sendable (Bool) -> Void)? = nil) {
        guard state?.token == token, let web, Console.isPage(web.url), let shell else { completion?(false); return }
        shell.send(.composer(input, token: token), web: web, completion: completion)
    }

    func textPasteConfigurationSupporting(_ supporting: UITextPasteConfigurationSupporting, transform item: UITextPasteItem) {
        let provider = item.itemProvider
        guard let state, let policy = state.attachments, acceptsAttachments(state.token, policy)
        else { item.setDefaultResult(); return }
        let offered = provider.registeredTypeIdentifiers.compactMap { UTType($0) }
        if provider.suggestedName == nil,
           offered.contains(where: { $0.conforms(to: .plainText) }),
           !offered.contains(where: { $0.conforms(to: .image) || $0 == .fileURL }) {
            item.setDefaultResult()
            return
        }
        let type: UTType?
        if policy.acceptsAny {
            type = offered.first(where: ComposerAttachmentPolicy.preferredImages.contains)
                ?? offered.first(where: { $0.conforms(to: .image) })
                ?? offered.first(where: { $0 != .fileURL && !$0.conforms(to: .plainText) })
                ?? offered.first(where: { $0 != .fileURL })
        } else {
            type = offered.first(where: policy.types.contains) ?? offered.first(where: { $0.conforms(to: .image) })
        }
        guard let type else { item.setDefaultResult(); return }
        let token = state.token
        let name = provider.suggestedName ?? "Attachment"
        readingAttachments += 1
        updateEnabledActions()
        provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { [weak self] data, error in
            Task { @MainActor in
                item.setNoResult()
                guard let self else { return }
                guard let data else {
                    self.finishedReading(token)
                    if self.acceptsAttachments(token, policy) {
                        self.showAttachmentError(error ?? CocoaError(.fileReadUnknown))
                    }
                    return
                }
                await self.attach([.paste(data, name: name, type: type)], token: token, policy: policy)
            }
        }
    }
}

@MainActor final class ComposerTextView: UITextView {
    private let draftUndo = UndoManager()
    override var undoManager: UndoManager? { draftUndo }
    var onKey: ((ComposerInput.Key) -> Void)?
    var completion = false, prediction = false, history = false, editingGoal = false

    override func insertText(_ text: String) {
        if text == "\n", markedTextRange == nil { onKey?(.enter) }
        else { super.insertText(text) }
    }

    override var keyCommands: [UIKeyCommand]? {
        var commands = super.keyCommands ?? []
        guard markedTextRange == nil else { return commands }
        func add(_ input: String, modifiers: UIKeyModifierFlags = []) {
            let command = UIKeyCommand(input: input, modifierFlags: modifiers, action: #selector(shortcut(_:)))
            command.wantsPriorityOverSystemBehavior = true
            commands.append(command)
        }
        add("\r", modifiers: .shift)
        if completion || prediction { add("\t") }
        if completion || editingGoal { add(UIKeyCommand.inputEscape) }
        if completion || history, let range = selectedTextRange, range.isEmpty {
            let caret = caretRect(for: range.start).midY
            if completion || caret <= caretRect(for: beginningOfDocument).midY { add(UIKeyCommand.inputUpArrow) }
            if completion || caret >= caretRect(for: endOfDocument).midY { add(UIKeyCommand.inputDownArrow) }
        }
        return commands
    }

    @objc private func shortcut(_ command: UIKeyCommand) {
        switch command.input {
        case "\r": super.insertText("\n")
        case "\t": onKey?(.tab)
        case UIKeyCommand.inputEscape: onKey?(.escape)
        case UIKeyCommand.inputUpArrow: onKey?(.up)
        case UIKeyCommand.inputDownArrow: onKey?(.down)
        default: break
        }
    }
}
