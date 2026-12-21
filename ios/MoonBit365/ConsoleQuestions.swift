import SwiftUI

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
                            arrow(step.back, "chevron.backward")
                            Text("\(step.index + 1) / \(step.count)").monospacedDigit()
                            arrow(step.forward, "chevron.forward")
                        }
                        .font(.subheadline)
                        .consoleGlassGroup()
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
                            .consoleFormRow(interactive: choice.action.enabled)
                        }
                        .buttonStyle(.plain)
                        .disabled(choice.action.disabled)
                        .accessibilityAddTraits(choice.selected ? .isSelected : [])
                        .accessibilityIdentifier("questions." + choice.id)
                    }
                    TextField(step.placeholder, text: Binding(get: { session.text }, set: session.edit), axis: .vertical)
                        .lineLimit(2...6)
                        .consoleFormRow()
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
            .consoleBar(edge: .bottom) {
                ViewThatFits(in: .horizontal) {
                    HStack {
                        skip
                        Spacer(minLength: 8)
                        primary
                    }
                    VStack(spacing: 8) { primary; skip }
                }
                .controlSize(.large)
                .padding(.horizontal, 20).padding(.vertical, 8)
            }
            .navigationTitle(step.heading).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Button("Done") { session.isSheetPresented = false }
            }
        }
    }

    private var skip: some View {
        let action = session.step.skip
        return Button(action.label) { session.queue.enqueue(action.id) }
            .consoleButton(prominent: false)
            .disabled(action.disabled)
    }

    private var primary: some View {
        let action = session.step.primary
        return Button(action.label) { session.queue.enqueue(action.id) }
            .consoleButton(prominent: true)
            .disabled(action.disabled)
            .accessibilityIdentifier("questions.primary")
    }

    private func arrow(_ action: ConsoleSettings.Control, _ symbol: String) -> some View {
        Button { session.queue.enqueue(action.id) } label: {
            Label(action.label, systemImage: symbol).labelStyle(.iconOnly)
                .frame(width: 44, height: 44).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .consoleGlass(in: Circle(), interactive: action.enabled)
        .disabled(action.disabled)
    }
}
