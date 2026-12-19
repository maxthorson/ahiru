// A scripted stand-in for the local model. Each call to `stream` plays the next step:
// a normal reply, a reply that dies partway, or one that goes silent. Every request is
// recorded so tests can check exactly what the model was told.
import Foundation
@testable import AhiruCore

final class FakeLLM: LLMClient, @unchecked Sendable {
    enum Step {
        case reply(String)
        case fail(after: String, LLMError)
        case stall(after: String)
    }
    struct Call { let system: String; let messages: [ChatMessage]; let think: Bool; let hasFormat: Bool }

    private let lock = NSLock()
    private var steps: [Step]
    private var _calls: [Call] = []
    var calls: [Call] { lock.withLock { _calls } }

    init(_ steps: [Step]) { self.steps = steps }

    var provider: ProviderInfo { ProviderInfo(label: "fake model (test)", model: "fake", local: true) }
    func status() async -> ProviderStatus { ProviderStatus(ok: true, models: ["fake"], message: "Ready", hint: "") }

    func stream(system: String, messages: [ChatMessage], think: Bool, format: [String: Any]?) -> AsyncThrowingStream<String, Error> {
        let step: Step? = lock.withLock {
            _calls.append(Call(system: system, messages: messages, think: think, hasFormat: format != nil))
            return steps.isEmpty ? nil : steps.removeFirst()
        }
        return AsyncThrowingStream { continuation in
            let task = Task {
                func play(_ text: String) async -> Bool {
                    for chunk in text.chunked(5) {
                        try? await Task.sleep(for: .milliseconds(1))
                        if Task.isCancelled { continuation.finish(throwing: CancellationError()); return false }
                        continuation.yield(chunk)
                    }
                    return true
                }
                switch step {
                case .reply(let text):
                    if await play(text) { continuation.finish() }
                case .fail(let text, let error):
                    if await play(text) { continuation.finish(throwing: error) }
                case .stall(let text):
                    if await play(text) {
                        try? await Task.sleep(for: .seconds(3600))
                        continuation.finish(throwing: CancellationError())
                    }
                case nil:
                    continuation.finish(throwing: LLMError("FakeLLM: no scripted reply left"))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

extension String {
    func chunked(_ n: Int) -> [String] {
        var out: [String] = []
        var i = startIndex
        while i < endIndex {
            let j = index(i, offsetBy: n, limitedBy: endIndex) ?? endIndex
            out.append(String(self[i..<j]))
            i = j
        }
        return out
    }
}

/// A model reply in the tutor's format: `<plan>{…}</plan>` then the message.
func reply(_ approach: String, state: String = "starting", move: String = "", fresh: Bool = false, topic: String = "series current",
           note: String = "", prerequisite: String = "", ta: String = "", text: String = "What do you think happens next?") -> String {
    let plan: [String: Any] = [
        "student_state": state, "their_words": "", "belief": "", "approach": approach, "why": "test", "move": move,
        "fresh_problem": fresh, "topic": topic, "memory_note": note, "prerequisite": prerequisite, "ta_question": ta,
    ]
    let json = String(data: try! JSONSerialization.data(withJSONObject: plan, options: [.sortedKeys]), encoding: .utf8)!
    return "<plan>\n\(json)\n</plan>\n\(text)"
}

/// Collects what the student would have seen while a turn streamed.
final class EventLog: @unchecked Sendable {
    private let lock = NSLock()
    private var _events: [TutorEvent] = []
    func add(_ e: TutorEvent) { lock.withLock { _events.append(e) } }
    var shownText: String {
        lock.withLock {
            var s = ""
            for e in _events { if case .retrying = e { s = "" } else if case .delta(let d) = e { s += d } }
            return s
        }
    }
    var allDeltas: String { lock.withLock { _events.compactMap { if case .delta(let d) = $0 { d } else { nil } }.joined() } }
    var retries: Int { lock.withLock { _events.filter { if case .retrying = $0 { true } else { false } }.count } }
    var activity: Int { lock.withLock { _events.filter { if case .activity = $0 { true } else { false } }.count } }
}
