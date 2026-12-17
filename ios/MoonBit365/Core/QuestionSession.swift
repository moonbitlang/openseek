import Combine

struct ConsoleQuestions: Decodable {
    struct Step: Decodable {
        let heading, title, answer, placeholder: String
        let index, count: Int
        let enabled: Bool
        let error: String?
        let choices: [ComposerControls.Option]
        let back, forward, skip, primary: ConsoleSettings.Control
    }

    let token, request: String
    let items: [Step]
}

/// Only the draft being typed can be ahead of the shared question model.
@MainActor final class QuestionSession: ObservableObject {
    let request: String
    private(set) var token: String
    @Published private(set) var step: ConsoleQuestions.Step
    @Published private(set) var text: String
    @Published private(set) var editFailed = false
    @Published var isSheetPresented = false {
        didSet {
            // The draft belongs to the request, but queued taps belong to the open sheet.
            if !isSheetPresented { queue.cancelPendingActions() }
        }
    }
    let queue = ConsoleFormQueue()

    init(_ panel: ConsoleQuestions, step: ConsoleQuestions.Step) {
        request = panel.request
        token = panel.token
        self.step = step
        text = step.answer
        queue.onEditFailure = { [weak self] in
            guard let self else { return }
            text = self.step.answer
            editFailed = true
        }
    }

    func resetEdits() {
        queue.reset()
        text = step.answer
        editFailed = false
    }

    func update(_ panel: ConsoleQuestions, step: ConsoleQuestions.Step) {
        token = panel.token
        if self.step.index != step.index { resetEdits() }
        if !queue.editing {
            if self.step.answer != step.answer { editFailed = false }
            text = step.answer
        }
        self.step = step
    }

    func edit(_ value: String) {
        guard !queue.acting, step.enabled else { return }
        editFailed = false
        text = value
        queue.enqueue("answer", value: value)
    }
}
