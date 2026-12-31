// Runs against the real local model. Skipped unless you opt in:
//   AHIRU_LIVE=1 swift test --filter LiveModelTests
import XCTest
@testable import AhiruCore

final class LiveModelTests: XCTestCase {
    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AHIRU_LIVE"] == "1", "set AHIRU_LIVE=1 to run against Ollama")
    }

    func testDidntClickChangesTheApproach() async throws {
        let settings = AhiruSettings()
        let client = OllamaClient(settings: settings)
        let lecture = try Sample.lecture()
        var t = StudyThread(goal: "series current", lectureId: lecture.id, origin: Origin(type: "homework"))
        t = try await runTurn(thread: t, text: "How is the current the same if the resistor resists it?", signal: nil,
                              lecture: lecture, memories: [], settings: settings, client: client) { _ in }
        let first = try XCTUnwrap(t.messages.last?.plan?.approach)
        t = try await runTurn(thread: t, text: "I guess they get stuck in the resistor? Isn't that what resisting means?", signal: "didnt_click",
                              lecture: lecture, memories: [], settings: settings, client: client) { _ in }
        let second = try XCTUnwrap(t.messages.last?.plan?.approach)
        print("first: \(first) → after didn't click: \(second)\n\(t.messages.last!.text)")
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(t.approaches.first?.outcome, "didnt_click")
    }

    func testReviewQuotesAreVerified() async throws {
        let client = OllamaClient(settings: AhiruSettings())
        let lecture = try Sample.lecture()
        let r = try await generateReview(for: lecture, client: client)
        print(r.keyIdeas.map { "\($0.title) [\($0.provenance)]" })
        XCTAssertFalse(r.keyIdeas.isEmpty)
        for k in r.keyIdeas where k.quote != nil { XCTAssertNotNil(locateQuote(k.quote!, in: lecture.segments)) }
        XCTAssertEqual(r.marks.count, lecture.marks.count)
    }
}
