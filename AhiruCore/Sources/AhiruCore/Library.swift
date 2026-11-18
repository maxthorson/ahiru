// Small operations on classes that both the app and tests use.
import Foundation

public struct AhiruError: LocalizedError {
    public var message: String
    public init(_ m: String) { message = m }
    public var errorDescription: String? { message }
}

extension Lecture {
    /// Replace the transcript. A new transcript invalidates the old review.
    public mutating func attachTranscript(_ text: String, source: String, shift: Double = 0) throws {
        let parsed = parseTranscript(text)
        guard !parsed.segments.isEmpty else { throw AhiruError("That transcript looks empty.") }
        segments = parsed.segments.map { s in
            // Whisper times start at the recording; shift onto the class clock so marks line up.
            Segment(id: s.id, start: s.start.map { $0 + shift }, end: s.end.map { $0 + shift }, text: s.text)
        }
        transcript = TranscriptInfo(format: parsed.format, hasTimes: parsed.hasTimes, source: source, attachedAt: nowISO())
        transcriptStatus = "ready"
        transcriptError = nil
        review = nil
    }
}

/// The demo lecture. SIMULATED: the transcript was written for the demo (not a real professor
/// or recording), and the notes and marks are what a student might have captured in class.
public enum Sample {
    public static func lecture() throws -> Lecture {
        guard let url = Bundle.module.url(forResource: "series-circuits", withExtension: "vtt") else { throw AhiruError("Sample transcript missing from the app bundle.") }
        var l = Lecture(title: "Series circuits (sample lecture)", course: "PHYS 208 (sample)", kind: "sample")
        try l.attachTranscript(try String(contentsOf: url, encoding: .utf8), source: "sample (written for the demo)")
        l.notes = """
        Series = one loop, no branches
        I same everywhere?? (KCL)
        R_eq = R1 + R2
        V = IR on each resistor, drops add to battery V (KVL)
        12V, 2Ω + 4Ω → 2A, 4V + 8V
        power: P = IV = I²R  → bigger R hotter in series
        HW 1-6, #5 is hard
        """
        l.marks = [
            Mark(t: 85, kind: .lost, text: "How is the current the same if the resistor resists it?"),
            Mark(t: 302, kind: .question, text: "If current isn’t used up, what IS the resistor using up? Energy how?"),
            Mark(t: 448, kind: .question, text: "Rabbit hole: if electrons drift at mm/s, how does the light turn on instantly?"),
        ]
        return l
    }
}
