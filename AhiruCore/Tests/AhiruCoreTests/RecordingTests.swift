// 10.5: recording again must never cost the student the recording they already have.
import XCTest
@testable import AhiruCore

@MainActor
private final class FakeMic: AudioCapture {
    var startError: Error?
    var arrival: AudioArrival = .began(Date())
    /// Runs once the microphone is open, before any audio arrives.
    var whileWaiting: () -> Void = {}
    /// Runs while macOS asks for permission.
    var whileAsking: () -> Void = {}
    var writes = true
    private(set) var url: URL?
    private(set) var cancelled = false

    func start(lectureId: String, url: URL) async throws {
        whileAsking()
        if let startError { throw startError }
        self.url = url
        if writes { try Data("new audio".utf8).write(to: url) }
    }
    func audioArrival() async -> AudioArrival { whileWaiting(); return arrival }
    /// How long the new recording lasts before Stop. Long enough by default.
    var lasts: TimeInterval = .infinity
    /// Runs while the new recording is still too short to replace the old one.
    var whileShort: () -> Void = {}
    private(set) var asked: TimeInterval?
    func keepsRecording(for seconds: TimeInterval) async -> Bool { asked = seconds; whileShort(); return lasts >= seconds }
    func cancel() { cancelled = true }
}

@MainActor
final class RecordingTests: XCTestCase {
    private var root: URL!
    private var store: Store!
    private var saved: Lecture!
    private var oldURL: URL!
    private let mic = FakeMic()

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("ahiru-test-\(newId())")
        store = Store(root: root)
        var l = Lecture(title: "Algorithms", course: "", kind: "captured")
        l.capture = CaptureInfo(startedAt: "2026-12-31T08:00:00.000Z")
        try l.attachTranscript("WEBVTT\n\n00:00:01.000 --> 00:00:03.000\nHello class", source: "test")
        l.audio = AudioInfo(ext: "caf", startOffset: 3.5, startedAt: "2026-12-31T08:00:03.500Z")
        l.audio?.bytes = 9
        l.audio?.endedAt = "2026-12-31T08:10:00.000Z"
        try store.save(l)
        saved = store.lecture(l.id)
        // The name every recording had before this change.
        oldURL = root.appendingPathComponent("audio/\(l.id).caf")
        try Data("old audio".utf8).write(to: oldURL)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: root) }

    private func record() async throws -> Lecture? {
        try await beginRecording(saved.id, store: store, mic: mic) { self.store.lecture(self.saved.id) }
    }

    private func audioFiles() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("audio").path).sorted()
    }

    private func assertOldRecordingUntouched(leftovers: Bool = false, line: UInt = #line) throws {
        let now = try XCTUnwrap(store.lecture(saved.id), line: line)
        XCTAssertEqual(now.audio, saved.audio, line: line)
        XCTAssertEqual(now.segments, saved.segments, line: line)
        XCTAssertEqual(now.transcript, saved.transcript, line: line)
        XCTAssertEqual(store.audioURL(now).flatMap { try? Data(contentsOf: $0) }, Data("old audio".utf8), line: line)
        if !leftovers { XCTAssertEqual(try audioFiles(), [oldURL.lastPathComponent], line: line) }
    }

    func test_10_5_startFailsOrPermissionRefused() async throws {
        mic.startError = AhiruError("Microphone access is off for Ahiru.")
        do { _ = try await record(); XCTFail("should have thrown") } catch {
            XCTAssertEqual(error.localizedDescription, "Microphone access is off for Ahiru.")
        }
        try assertOldRecordingUntouched()
    }

    func test_10_5_noAudioArrivesIsAnError() async throws {
        mic.arrival = .silent
        do { _ = try await record(); XCTFail("a recording with nothing in it must not look fine") } catch {
            XCTAssertTrue(error.localizedDescription.contains("earlier recording"), error.localizedDescription)
        }
        XCTAssertTrue(mic.cancelled)
        try assertOldRecordingUntouched()
    }

    func test_10_5_noAudioOnAFirstRecordingLeavesNoRecording() async throws {
        store.removeAudio(saved.id)
        saved.audio = nil
        try store.save(saved)
        mic.arrival = .silent
        do { _ = try await record(); XCTFail("should have thrown") } catch {
            XCTAssertFalse(error.localizedDescription.contains("earlier recording"), error.localizedDescription)
        }
        XCTAssertNil(store.lecture(saved.id)?.audio)
        XCTAssertEqual(try audioFiles(), [])
    }

    func test_10_5_stoppedBeforeAnyAudio() async throws {
        mic.arrival = .stopped
        let result = try await record()
        XCTAssertNil(result)
        try assertOldRecordingUntouched()
    }

    func test_10_5_stoppingEarlyDoesNotRewriteTheOldDetails() async throws {
        mic.arrival = .stopped
        mic.whileWaiting = { [self] in
            var l = store.lecture(saved.id)!
            l.recordingEnded(url: mic.url!, bytes: 0)
            _ = try? store.save(l)
        }
        _ = try await record()
        try assertOldRecordingUntouched()
    }

    func test_10_5_appQuitsBeforeAudioArrives() async throws {
        var onDisk: Lecture?
        var oldAudio: Data?
        mic.whileWaiting = { [self] in // what the next launch would find
            let relaunched = Store(root: root)
            onDisk = relaunched.lecture(saved.id)
            oldAudio = onDisk.flatMap { relaunched.audioURL($0) }.flatMap { try? Data(contentsOf: $0) }
        }
        _ = try await record()
        XCTAssertEqual(onDisk?.audio, saved.audio)
        XCTAssertEqual(oldAudio, Data("old audio".utf8))
    }

    func test_10_5_newRecordingReplacesTheOldOnceAudioArrives() async throws {
        mic.arrival = .began(parseISO("2026-12-31T08:20:00.000Z")!)
        let result = try await record()
        let l = try XCTUnwrap(result)
        XCTAssertEqual(l.audio?.startOffset ?? 0, 1200, accuracy: 0.001)
        XCTAssertNil(l.audio?.endedAt)
        XCTAssertEqual(store.lecture(saved.id)?.audio, l.audio)
        XCTAssertEqual(store.audioURL(l), mic.url)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(store.audioURL(l))), Data("new audio".utf8))
        XCTAssertEqual(try audioFiles().count, 1, "the replaced recording is removed")

        var ended = l
        ended.recordingEnded(url: try XCTUnwrap(mic.url), bytes: 42)
        XCTAssertEqual(ended.audio?.bytes, 42)
        XCTAssertNotNil(ended.audio?.endedAt)
    }

    /// Stop and Record share a spot, so a double-click on Stop starts a new recording.
    func test_10_5_stoppingSoonAfterAudioArrivesKeepsTheOldRecording() async throws {
        mic.lasts = 0.3
        mic.whileShort = { [self] in
            XCTAssertEqual(store.lecture(saved.id)?.audio, saved.audio, "still the class's recording")
            var l = store.lecture(saved.id)!
            l.recordingEnded(url: mic.url!, bytes: 13)
            _ = try? store.save(l)
        }
        let result = try await record()
        XCTAssertNil(result)
        XCTAssertEqual(mic.asked, replaceRecordingAfter)
        try assertOldRecordingUntouched()
    }

    func test_10_5_classEndedWhileTheNewRecordingIsShortKeepsTheOldOne() async throws {
        mic.whileShort = { [self] in
            var l = store.lecture(saved.id)!
            l.capture?.endedAt = nowISO()
            _ = try? store.save(l)
        }
        let result = try await record()
        XCTAssertNil(result)
        XCTAssertTrue(mic.cancelled)
        try assertOldRecordingUntouched()
    }

    func test_10_5_aShortFirstRecordingIsKept() async throws {
        store.removeAudio(saved.id)
        saved.audio = nil
        try store.save(saved)
        mic.lasts = 0.3
        let result = try await record()
        XCTAssertNotNil(result?.audio)
        XCTAssertNil(mic.asked, "there is nothing to protect, so nothing to wait for")
    }

    func test_10_5_oldAudioStaysIfTheNewDetailsCannotBeSaved() async throws {
        let lectures = root.appendingPathComponent("lectures")
        mic.whileWaiting = { try? FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: lectures.path) }
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: lectures.path) }
        do { _ = try await record(); XCTFail("should have thrown") } catch {}
        XCTAssertTrue(mic.cancelled)
        try assertOldRecordingUntouched()
    }

    func test_10_5_marksMadeWhileWaitingAreKept() async throws {
        mic.whileWaiting = { [self] in
            var l = store.lecture(saved.id)!
            l.marks.append(Mark(t: 5, kind: .lost))
            _ = try? store.save(l)
        }
        _ = try await record()
        XCTAssertEqual(store.lecture(saved.id)?.marks.count, 1)
    }

    func test_10_5_classEndedOrDeletedWhileAskingForPermission() async throws {
        mic.whileAsking = { [self] in
            var l = store.lecture(saved.id)!
            l.capture?.endedAt = nowISO()
            _ = try? store.save(l)
        }
        let afterEnd = try await record()
        XCTAssertNil(afterEnd)
        XCTAssertTrue(mic.cancelled)
        try assertOldRecordingUntouched()

        mic.whileAsking = { [self] in store.deleteLecture(saved.id) }
        let afterDelete = try await record()
        XCTAssertNil(afterDelete)
        XCTAssertNil(store.lecture(saved.id), "a deleted class must not come back")
        XCTAssertEqual(try audioFiles(), [])
    }

    func test_10_5_deletingAClassRemovesEveryRecordingFile() async throws {
        _ = try await record()
        store.deleteLecture(saved.id)
        XCTAssertEqual(try audioFiles(), [])
    }
}
