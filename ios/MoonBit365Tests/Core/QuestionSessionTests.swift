import XCTest
@testable import MoonBit365

@MainActor final class QuestionSessionTests: XCTestCase {
    func testQuestionCoalescesEditsBeforeOneSubmitAndStopsOnRejection() {
        let queue = ConsoleFormQueue()
        var sent: [String] = []
        var complete: ((Bool) -> Void)?
        queue.submit = { id, value, done in
            sent.append(value ?? id)
            complete = done
        }
        queue.enqueue("answer", value: "A")
        queue.enqueue("answer", value: "AB")
        queue.enqueue("answer", value: "ABC")
        queue.enqueue("primary")
        queue.enqueue("primary")
        XCTAssertEqual(sent, ["A"])
        complete?(true)
        XCTAssertEqual(sent, ["A", "ABC"])
        complete?(true)
        XCTAssertEqual(sent, ["A", "ABC", "primary"])
        complete?(true)
        queue.enqueue("answer", value: "D")
        queue.enqueue("primary")
        complete?(false)
        XCTAssertEqual(sent, ["A", "ABC", "primary", "D"])
    }

    private func makeQuestionSession() throws -> QuestionSession {
        struct Fixture: Decodable {
            let questions: Snapshot<ConsoleQuestions>
        }
        let panel = try JSONDecoder().decode(Fixture.self, from: shellFixture()).questions.data
        return QuestionSession(panel, step: try XCTUnwrap(panel.items.first))
    }

    private func publishAnswer(_ text: String, token: String, to session: QuestionSession, index: Int = 0) {
        let original = session.step
        let step = ConsoleQuestions.Step(heading: original.heading, title: original.title, answer: text,
            placeholder: original.placeholder, index: index, count: 2, enabled: true, error: nil,
            choices: [], back: original.back, forward: original.forward, skip: original.skip, primary: original.primary)
        session.update(.init(token: token, request: session.request, items: [step]), step: step)
    }

    func testQuestionDismissalKeepsTheLatestEditAndCancelsQueuedTaps() throws {
        let session = try makeQuestionSession()
        var sent: [String] = []
        var complete: ((Bool) -> Void)?
        session.queue.submit = { [weak session] id, value, done in
            if let session { sent.append(session.token + ":" + (value ?? id)) }
            complete = done
        }
        publishAnswer("A", token: "first", to: session)
        session.isSheetPresented = true
        session.edit("AB")
        session.edit("ABC")
        session.queue.enqueue("primary")
        session.isSheetPresented = false
        XCTAssertEqual(sent, ["first:AB"])

        session.isSheetPresented = true
        XCTAssertEqual(session.text, "ABC")
        publishAnswer("AB", token: "second", to: session)
        complete?(true)
        XCTAssertEqual(session.text, "ABC")
        XCTAssertEqual(sent, ["first:AB", "second:ABC"])
        publishAnswer("ABC", token: "third", to: session)
        complete?(true)
        XCTAssertEqual(sent, ["first:AB", "second:ABC"])
        session.queue.enqueue("primary")
        XCTAssertEqual(sent, ["first:AB", "second:ABC", "third:primary"])
    }

    func testQuestionEditRejectedWhileClosedRestoresTheConfirmedAnswerOnReopen() throws {
        let session = try makeQuestionSession()
        var edits: [String: (Bool) -> Void] = [:]
        session.queue.submit = { _, value, done in
            if let value { edits[value] = done }
        }
        publishAnswer("A", token: "first", to: session)
        session.isSheetPresented = true
        session.edit("AB")
        session.edit("ABC")
        session.isSheetPresented = false
        publishAnswer("AB", token: "second", to: session)
        try XCTUnwrap(edits["AB"])(true)
        try XCTUnwrap(edits["ABC"])(false)
        session.isSheetPresented = true
        XCTAssertEqual(session.text, "AB")
        XCTAssertTrue(session.editFailed)
    }

    func testQuestionRejectsQueuedSubmitAndRestoresTheLatestSharedAnswer() throws {
        let session = try makeQuestionSession()
        var complete: ((Bool) -> Void)?
        var submits: [String] = []
        session.queue.submit = { [weak session] id, _, done in
            if id == "primary", let session { submits.append(session.token + ":" + session.step.answer) }
            complete = done
        }
        publishAnswer("A", token: "first", to: session)
        session.edit("B")
        session.queue.enqueue("primary")
        complete?(false)
        XCTAssertTrue(submits.isEmpty)
        XCTAssertEqual(session.text, "A")
        XCTAssertTrue(session.editFailed)

        session.edit("C")
        session.queue.enqueue("primary")
        session.queue.enqueue("primary")
        publishAnswer("C", token: "latest", to: session)
        complete?(true)
        XCTAssertEqual(submits, ["latest:C"])
        XCTAssertFalse(session.editFailed)
        complete?(true)

        session.edit("late")
        let stale = try XCTUnwrap(complete)
        session.queue.enqueue("primary")
        publishAnswer("next", token: "second", to: session, index: 1)
        session.edit("new")
        stale(false)
        XCTAssertEqual(session.text, "new")
        XCTAssertFalse(session.editFailed)
        session.resetEdits()
        complete?(false)
        XCTAssertEqual(session.text, "next")
        XCTAssertFalse(session.editFailed)
        XCTAssertEqual(submits, ["latest:C"])
    }
}
