/// Each edit can replace the token. Send the latest text before a tap and
/// never replay a second tap against controls published by the first one.
@MainActor final class ConsoleFormQueue {
    typealias Submit = (String, String?, @escaping (Bool) -> Void) -> Void
    var submit: Submit?
    private var pending: [(id: String, value: String?)] = []
    private enum State { case idle, editing, acting }
    private var state = State.idle
    var editing: Bool { state == .editing }
    var acting: Bool { state == .acting || pending.contains { $0.value == nil } }

    func enqueue(_ id: String, value: String? = nil) {
        if value == nil && acting { return }
        if value != nil, pending.last?.id == id, pending.last?.value != nil { pending.removeLast() }
        pending.append((id, value))
        advance()
    }

    private func advance() {
        guard state == .idle, !pending.isEmpty, let submit else { return }
        let (id, value) = pending.removeFirst()
        state = value == nil ? .acting : .editing
        submit(id, value) { [weak self] success in
            guard let self else { return }
            state = .idle
            if !success { pending.removeAll() }
            advance()
        }
    }
}
