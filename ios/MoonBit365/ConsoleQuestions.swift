import SwiftUI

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

struct ConsoleQuestionBar: View {
    var session: QuestionSession?

    var body: some View {
        if let session {
            Prompt(session: session).id(session.request)
        } else {
            Color.clear.frame(height: 0)
        }
    }

    private struct Prompt: View {
        @ObservedObject var session: QuestionSession

        var body: some View {
            let step = session.step
            Button { session.isSheetPresented = true } label: {
                HStack(spacing: 12) {
                    Image(systemName: "questionmark.bubble.fill").font(.title2).foregroundStyle(.tint)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(step.heading + (step.count > 1 ? "  \(step.index + 1) / \(step.count)" : ""))
                            .font(.caption).foregroundStyle(.secondary)
                        Text(step.title).font(.subheadline.weight(.medium)).lineLimit(2)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up").foregroundStyle(.secondary)
                }
                .padding(12)
                .consoleGlass(in: RoundedRectangle(cornerRadius: 20), interactive: true)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .accessibilityIdentifier("questions.open")
            .sheet(isPresented: $session.isSheetPresented) {
                QuestionSheet(session: session)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
        }
    }
}

private struct QuestionSheet: View {
    @ObservedObject var session: QuestionSession

    var body: some View {
        let step = session.step
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if step.count > 1 {
                        HStack {
                            arrow(step.back, "chevron.left")
                            Text("\(step.index + 1) / \(step.count)").monospacedDigit()
                            arrow(step.forward, "chevron.right")
                        }
                        .font(.subheadline)
                    }
                    Text(step.title).font(.title3.weight(.semibold)).textSelection(.enabled)
                    ForEach(step.choices) { choice in
                        Button { session.queue.enqueue(choice.id) } label: {
                            HStack {
                                Image(systemName: choice.selected ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(.tint)
                                Text(choice.action.label).multilineTextAlignment(.leading)
                                Spacer()
                            }
                            .padding(14)
                            .background(.quaternary, in: RoundedRectangle(cornerRadius: 16))
                        }
                        .buttonStyle(.plain)
                        .disabled(choice.action.disabled)
                        .accessibilityAddTraits(choice.selected ? .isSelected : [])
                        .accessibilityIdentifier("questions." + choice.id)
                    }
                    TextField(step.placeholder, text: Binding(get: { session.text }, set: session.edit), axis: .vertical)
                        .lineLimit(2...6)
                        .padding(14)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 16))
                        .disabled(!step.enabled)
                        .accessibilityIdentifier("questions.answer")
                    if session.editFailed {
                        Text("Couldn’t save your answer. Please enter it again.")
                            .foregroundStyle(.red).font(.callout)
                    } else if let error = step.error {
                        Text(error).foregroundStyle(.red).font(.callout)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
                .id(step.index)
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom) {
                HStack {
                    Button(step.skip.label) { session.queue.enqueue(step.skip.id) }
                        .disabled(step.skip.disabled)
                    Spacer()
                    Button(step.primary.label) { session.queue.enqueue(step.primary.id) }
                        .consoleButton(prominent: true)
                        .disabled(step.primary.disabled)
                        .accessibilityIdentifier("questions.primary")
                }
                .padding(.horizontal, 20).padding(.vertical, 8)
                .background(.bar)
            }
            .navigationTitle(step.heading).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Button("Done") { session.isSheetPresented = false }
            }
        }
    }

    private func arrow(_ action: ConsoleSettings.Control, _ symbol: String) -> some View {
        Button(action.label, systemImage: symbol) { session.queue.enqueue(action.id) }
            .labelStyle(.iconOnly)
            .frame(minWidth: 44, minHeight: 44)
            .disabled(action.disabled)
    }
}
