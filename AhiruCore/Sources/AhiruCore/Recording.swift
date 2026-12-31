// Replacing a class recording without ever risking the one you already have.
import Foundation

/// What happened after the microphone was opened.
public enum AudioArrival: Equatable, Sendable {
    /// Audio is arriving, and this is when it began.
    case began(Date)
    /// Recording was stopped before any audio arrived.
    case stopped
    /// The microphone opened but nothing came from it.
    case silent
}

/// The microphone, or a stand-in for it in tests.
@MainActor public protocol AudioCapture: AnyObject {
    func start(lectureId: String, url: URL) async throws
    func audioArrival() async -> AudioArrival
    /// True once the recording has run this long, false if it was stopped sooner.
    func keepsRecording(for seconds: TimeInterval) async -> Bool
    func cancel()
}

/// How long a new recording runs before it replaces the one the class already has.
public let replaceRecordingAfter: TimeInterval = 10

/// Starts a recording and, once audio is really arriving, makes it the class's recording. If
/// the class already has one, the new one must also run for `replaceRecordingAfter` seconds.
/// Until then the class keeps the recording it already had, on disk and in its details, so a
/// refused permission, a dead microphone, an early Stop, or a crash can't lose it.
///
/// `current` returns the class as it is now: marks and notes can change while this waits.
/// Returns the saved class, or nil if recording was stopped (or the class ended) first.
@MainActor
public func beginRecording(_ id: String, store: Store, mic: some AudioCapture, current: () -> Lecture?) async throws -> Lecture? {
    guard let before = current() else { return nil }
    let url = store.newAudioURL(id, ext: "caf")
    var kept = false
    defer { if !kept { store.discardAudio(url) } }

    try await mic.start(lectureId: id, url: url)
    // macOS may have been asking for permission for a while; the class can be over by now.
    func stillWanted() -> Lecture? { current().flatMap { $0.isCapturing == before.isCapturing ? $0 : nil } }
    guard stillWanted() != nil else { mic.cancel(); return nil }

    switch await mic.audioArrival() {
    case .stopped:
        return nil
    case .silent:
        mic.cancel()
        throw AhiruError("No sound came from the microphone, so nothing was recorded.\(before.audio == nil ? "" : " Your earlier recording is still here.") Check the microphone in System Settings → Sound → Input, then try again.")
    case .began(let began):
        if before.audio != nil, await !mic.keepsRecording(for: replaceRecordingAfter) { return nil }
        guard var l = stillWanted() else { mic.cancel(); return nil }
        l.audio = AudioInfo(ext: url.pathExtension, file: url.lastPathComponent,
                            startOffset: l.recordingOffset(audioStartedAt: began), startedAt: isoString(began))
        do { l = try store.save(l) } catch { mic.cancel(); throw error }
        kept = true
        store.removeAudio(id, except: url) // only now is the earlier recording replaced
        return l
    }
}

extension Lecture {
    /// Notes that the recording at `url` ended. Does nothing if that recording never became the
    /// class's own, so stopping early can't change the details of the one that's kept.
    public mutating func recordingEnded(url: URL, bytes: Int?) {
        guard audio?.fileName(id) == url.lastPathComponent else { return }
        audio?.endedAt = nowISO()
        audio?.bytes = bytes
    }
}
