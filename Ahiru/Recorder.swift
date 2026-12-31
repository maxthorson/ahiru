// Class audio recording. Only starts when you press Record, writes straight to your
// Ahiru folder, and is always visible: a red menu-bar item with Stop appears while it
// runs (and macOS shows its own microphone indicator too).
import AVFoundation
import AhiruCore
import Observation

@MainActor @Observable
final class Recorder: AudioCapture {
    private(set) var isRecording = false
    private(set) var lectureId: String?
    private(set) var startedAt: Date?
    private var recorder: AVAudioRecorder?

    /// Records AAC in a CAF file (CAF stays readable even if the app quits unexpectedly).
    func start(lectureId: String, url: URL) async throws {
        guard !isRecording else { return }
        let granted = await AVCaptureDevice.requestAccess(for: .audio)
        guard granted else {
            throw AhiruError("Microphone access is off for Ahiru. Turn it on in System Settings → Privacy & Security → Microphone.")
        }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 16_000, // speech; whisper uses 16 kHz anyway
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 32_000, // ~15 MB per hour
        ]
        let r = try AVAudioRecorder(url: url, settings: settings)
        guard r.record() else { throw AhiruError("Couldn’t start recording. Is a microphone available?") }
        recorder = r
        self.lectureId = lectureId
        startedAt = Date()
        isRecording = true
    }

    /// Waits until the microphone is really delivering audio, then returns when that began.
    /// Opening a microphone can take seconds, and the recording has nothing in it until then.
    /// `.silent` means no audio arrived within 10 seconds.
    func audioArrival() async -> AudioArrival {
        guard let r = recorder else { return .stopped }
        for _ in 0..<500 {
            guard recorder === r else { return .stopped }
            let recorded = r.currentTime
            if recorded > 0 {
                let began = Date(timeIntervalSinceNow: -recorded)
                startedAt = began
                return .began(began)
            }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return .silent
    }

    func keepsRecording(for seconds: TimeInterval) async -> Bool {
        guard let r = recorder else { return false }
        while r.currentTime < seconds {
            try? await Task.sleep(for: .milliseconds(20))
            guard recorder === r else { return false }
        }
        return true
    }

    func cancel() { stop() }

    /// Stops and returns the file and its size in bytes.
    @discardableResult
    func stop() -> (url: URL, bytes: Int?)? {
        guard let r = recorder else { return nil }
        r.stop()
        let size = (try? FileManager.default.attributesOfItem(atPath: r.url.path)[.size] as? Int) ?? nil
        recorder = nil
        isRecording = false
        lectureId = nil
        startedAt = nil
        return (r.url, size)
    }
}
