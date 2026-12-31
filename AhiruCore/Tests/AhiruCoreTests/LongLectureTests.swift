// From the first real lecture studied with qwen3.6 (2026-12-31): on a long transcript the model
// often skipped its hidden plan, so a correct solve went unrecorded, and it said "the professor
// mentioned…" about things the professor never said. These pin down the rules that stop that.
import XCTest
@testable import AhiruCore

final class LongLectureTests: XCTestCase {
    let settings = AhiruSettings()

    func turn(_ t: StudyThread, _ text: String, signal: String? = nil, lecture: Lecture? = nil,
              _ fake: FakeLLM, log: EventLog = EventLog()) async throws -> StudyThread {
        try await runTurn(thread: t, text: text, signal: signal, lecture: lecture, memories: [],
                          settings: settings, client: fake) { log.add($0) }
    }

    // MARK: 2.8 The format rules stay close to the reply

    func test_2_8_formatAndCitationRulesComeAfterTheTranscript() throws {
        let l = try Sample.lecture()
        let t = StudyThread(goal: "Why is current the same?", lectureId: l.id, origin: Origin(type: "homework"))
        let s = buildSystem(thread: t, lecture: l, memories: [], settings: settings, signal: nil)
        let lastSegment = try XCTUnwrap(s.range(of: l.segments.last!.text))
        let after = s[lastSegment.upperBound...]
        XCTAssertTrue(after.contains("<plan>"), "the plan rule is repeated after the transcript")
        XCTAssertTrue(after.contains("[s12]"), "so is the citation rule")
    }

    func test_2_8_noCitationReminderWithoutALecture() {
        let t = StudyThread(goal: "Why is current the same?", origin: Origin(type: "homework"))
        let s = buildSystem(thread: t, lecture: nil, memories: [], settings: settings, signal: nil)
        XCTAssertTrue(s.hasSuffix(formatReminder(hasLecture: false)))
        XCTAssertFalse(formatReminder(hasLecture: false).contains("[s12]"))
    }
}
