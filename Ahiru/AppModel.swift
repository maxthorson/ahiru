// The app's state and every action the screens can take. Views stay thin; anything
// that decides how Ahiru teaches lives in AhiruCore.
import AhiruCore
import AppKit
import Observation
import SwiftUI

enum Route: Hashable {
    case home, questions, memory
    case lecture(String)
    case thread(String)
}

/// What the study screen shows while Ahiru is answering.
struct StreamState {
    var userText: String
    var signal: String?
    var plan: Plan?
    var text = ""
    var retrying = false
}

@MainActor @Observable
final class AppModel {
    let store: Store
    let recorder = Recorder()
    var settings: AhiruSettings
    var lectures: [Lecture] = []
    var threads: [StudyThread] = []
    var memory: [MemoryItem] = []
    var questions: [SavedQuestion] = []
    var route: Route? = .home
    var llmStatus: ProviderStatus?
    var whisper: WhisperStatus
    var streaming: [String: StreamState] = [:]
    var reviewing: Set<String> = []
    var errorMessage: String?
    /// A short confirmation shown at the bottom of the window ("Saved to Questions").
    var notice: String?
    private var noticeTask: Task<Void, Never>?

    func flash(_ text: String) {
        notice = text
        // VoiceOver users don't see the toast, so say it.
        AccessibilityNotification.Announcement(text).post()
        noticeTask?.cancel()
        noticeTask = Task { try? await Task.sleep(for: .seconds(2.5)); if !Task.isCancelled { notice = nil } }
    }

    init() {
        let store = Store()
        let s = store.settings()
        self.store = store
        settings = s
        whisper = whisperStatus(settings: s, store: store)
        reload()
        // A transcription can't survive the app quitting; don't leave it looking busy forever.
        for var l in lectures where l.transcriptStatus == "transcribing" {
            l.transcriptStatus = "error"
            l.transcriptError = "Ahiru was closed during transcription. Your recording is safe; press Transcribe again."
            save(l)
        }
        // Keep the model status honest: re-check every few seconds while it isn't ready
        // (e.g. Ollama was just started), and every minute otherwise.
        Task { [weak self] in
            while let self {
                await self.refreshStatus()
                try? await Task.sleep(for: .seconds(self.llmStatus?.ok == true ? 60 : 5))
            }
        }
    }

    var client: OllamaClient { OllamaClient(settings: settings) }

    func reload() {
        lectures = store.lectures()
        threads = store.threads()
        memory = store.memory()
        questions = store.questions()
    }

    func refreshStatus() async {
        llmStatus = await client.status()
        whisper = whisperStatus(settings: settings, store: store)
    }

    func show(_ error: Error) { errorMessage = error.localizedDescription }

    // MARK: lookup & save

    func lecture(_ id: String?) -> Lecture? { id.flatMap { id in lectures.first { $0.id == id } } }
    func thread(_ id: String?) -> StudyThread? { id.flatMap { id in threads.first { $0.id == id } } }

    func save(_ l: Lecture) {
        do {
            let saved = try store.save(l)
            if let i = lectures.firstIndex(where: { $0.id == l.id }) { lectures[i] = saved } else { lectures.insert(saved, at: 0) }
        } catch { show(error) }
    }

    func save(_ t: StudyThread) {
        do {
            let saved = try store.save(t)
            if let i = threads.firstIndex(where: { $0.id == t.id }) { threads[i] = saved } else { threads.insert(saved, at: 0) }
        } catch { show(error) }
    }

    func modifyLecture(_ id: String, _ change: (inout Lecture) -> Void) {
        guard var l = lecture(id) else { return }
        change(&l)
        save(l)
    }

    // MARK: classes

    func startClass(title: String, course: String) {
        var l = Lecture(title: title.trimmingCharacters(in: .whitespaces), course: course.trimmingCharacters(in: .whitespaces), kind: "captured")
        l.capture = CaptureInfo(startedAt: nowISO(), endedAt: nil)
        save(l)
        route = .lecture(l.id)
    }

    func elapsed(_ l: Lecture) -> Double {
        Date().timeIntervalSince(parseISO(l.capture?.startedAt) ?? parseISO(l.createdAt) ?? Date())
    }

    func loadSample() {
        if let existing = lectures.first(where: { $0.kind == "sample" }) { route = .lecture(existing.id); return }
        do {
            let l = try Sample.lecture()
            save(l)
            route = .lecture(l.id)
        } catch { show(error) }
    }

    func importTranscript(title: String, course: String, text: String, source: String) {
        var l = Lecture(title: title, course: course, kind: "imported")
        do {
            try l.attachTranscript(text, source: source)
            save(l)
            route = .lecture(l.id)
        } catch { show(error) }
    }

    func attachTranscript(_ id: String, text: String, source: String) {
        guard var l = lecture(id) else { return }
        do { try l.attachTranscript(text, source: source); save(l) } catch { show(error) }
    }

    @discardableResult
    func addMark(_ id: String, kind: MarkKind) -> Mark? {
        guard let l = lecture(id) else { return nil }
        let m = Mark(t: elapsed(l), kind: kind)
        modifyLecture(id) { $0.marks.append(m); $0.marks.sort { $0.t < $1.t } }
        return m
    }

    func setMarkText(_ id: String, markId: String, text: String) {
        modifyLecture(id) { l in
            if let i = l.marks.firstIndex(where: { $0.id == markId }) { l.marks[i].text = String(text.prefix(500)) }
        }
    }

    func toggleMarkDone(_ id: String, markId: String) {
        modifyLecture(id) { l in
            if let i = l.marks.firstIndex(where: { $0.id == markId }) { l.marks[i].done = !(l.marks[i].done ?? false) }
        }
    }

    func deleteMark(_ id: String, markId: String) { modifyLecture(id) { $0.marks.removeAll { $0.id == markId } } }

    func setNotes(_ id: String, _ notes: String) { modifyLecture(id) { $0.notes = notes } }

    func endClass(_ id: String) {
        if recorder.lectureId == id { stopRecording() }
        modifyLecture(id) { $0.capture?.endedAt = nowISO() }
    }

    func deleteLecture(_ id: String) {
        if recorder.lectureId == id { stopRecording() }
        store.deleteLecture(id)
        lectures.removeAll { $0.id == id }
        route = .home
    }

    // MARK: recording

    func startRecording(_ id: String) async {
        guard let l = lecture(id) else { return }
        let offset = l.isCapturing ? elapsed(l) : 0
        store.removeAudio(id)
        do {
            try await recorder.start(lectureId: id, url: store.audioURL(id, ext: "caf"))
            modifyLecture(id) { $0.audio = AudioInfo(ext: "caf", startOffset: offset) }
        } catch { show(error) }
    }

    func stopRecording() {
        guard let id = recorder.lectureId else { return }
        let bytes = recorder.stop()
        modifyLecture(id) { $0.audio?.endedAt = nowISO(); $0.audio?.bytes = bytes }
    }

    func deleteRecording(_ id: String) {
        if recorder.lectureId == id { stopRecording() }
        store.removeAudio(id)
        modifyLecture(id) { $0.audio = nil }
    }

    func transcribeRecording(_ id: String) async {
        guard let l = lecture(id), let audio = l.audio else { return }
        modifyLecture(id) { $0.transcriptStatus = "transcribing"; $0.transcriptError = nil }
        let url = store.audioURL(id, ext: audio.ext)
        let settings = settings, store = store
        do {
            let vtt = try await Task.detached { try await transcribe(audio: url, settings: settings, store: store) }.value
            guard var fresh = lecture(id) else { return }
            try fresh.attachTranscript(vtt, source: "local transcription (whisper.cpp)", shift: audio.startOffset)
            save(fresh)
        } catch {
            modifyLecture(id) { $0.transcriptStatus = "error"; $0.transcriptError = error.localizedDescription }
        }
    }

    func makeReview(_ id: String) async {
        guard let l = lecture(id) else { return }
        reviewing.insert(id)
        defer { reviewing.remove(id) }
        do {
            let client = client
            let review = try await Task.detached { try await generateReview(for: l, client: client) }.value
            modifyLecture(id) { $0.review = review }
        } catch { show(error) }
    }

    // MARK: study sessions

    func startThread(goal: String, title: String? = nil, lectureId: String? = nil, origin: Origin,
                     parentId: String? = nil, branchFrom: String? = nil, firstMessage: String? = nil) {
        let t = StudyThread(goal: goal, title: title, lectureId: lectureId, parentId: parentId, branchFromMessageId: branchFrom, origin: origin)
        save(t)
        if let parentId, var parent = thread(parentId) {
            parent.sideTrips = (parent.sideTrips ?? []) + [SideTrip(threadId: t.id, title: t.title, fromMessageId: branchFrom)]
            save(parent)
        }
        route = .thread(t.id)
        if let firstMessage { send(t.id, text: firstMessage) }
    }

    func send(_ id: String, text: String, signal: String? = nil) {
        guard let t = thread(id), streaming[id] == nil else { return }
        let display = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && signal != nil ? "That didn’t click." : text
        streaming[id] = StreamState(userText: display, signal: signal)
        let lecture = lecture(t.lectureId), memories = memory, settings = settings, client = client
        Task {
            do {
                let updated = try await runTurn(thread: t, text: text, signal: signal, lecture: lecture, memories: memories,
                                                settings: settings, client: client) { event in
                    // Main-queue hops keep events in order.
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated {
                            guard var s = self.streaming[id] else { return }
                            switch event {
                            case .plan(let p): s.plan = p
                            case .delta(let d): s.text += d
                            case .retrying: s.retrying = true; s.text = ""
                            }
                            self.streaming[id] = s
                        }
                    }
                }
                // Let queued stream events land before swapping in the final message.
                await Task.yield()
                save(updated)
            } catch {
                show(error)
            }
            streaming[id] = nil
        }
    }

    func pause(_ id: String, note: String) {
        guard var t = thread(id) else { return }
        t.status = "paused"
        t.pausedNote = note
        save(t)
        route = .home
        flash("Your place is saved. Pick it up from Home whenever you’re ready.")
    }

    func deleteThread(_ id: String) {
        store.deleteThread(id)
        threads.removeAll { $0.id == id }
        route = .home
    }

    func setProposal(_ threadId: String, messageId: String, status: String) {
        guard var t = thread(threadId), let i = t.messages.firstIndex(where: { $0.id == messageId }) else { return }
        t.messages[i].memoryProposal?.status = status
        save(t)
    }

    // MARK: memory

    func addMemory(_ item: MemoryItem) {
        memory.insert(item, at: 0)
        persistMemory()
    }

    func updateMemory(_ id: String, text: String? = nil, enabled: Bool? = nil) {
        guard let i = memory.firstIndex(where: { $0.id == id }) else { return }
        if let text, !text.trimmingCharacters(in: .whitespaces).isEmpty, text != memory[i].text { memory[i].text = text; memory[i].edited = true }
        if let enabled { memory[i].enabled = enabled }
        memory[i].updatedAt = nowISO()
        persistMemory()
    }

    func deleteMemory(_ id: String) {
        memory.removeAll { $0.id == id }
        persistMemory()
    }

    private func persistMemory() { do { try store.saveMemory(memory) } catch { show(error) } }

    // MARK: saved questions

    func saveQuestion(_ text: String, kind: String, threadId: String? = nil, lectureId: String? = nil) {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        questions.insert(SavedQuestion(text: q, kind: kind, threadId: threadId, lectureId: lectureId), at: 0)
        persistQuestions()
        flash(kind == "ta" ? "Saved to Questions → For my TA" : "Saved to Questions → To research")
    }

    func toggleQuestionDone(_ id: String) {
        if let i = questions.firstIndex(where: { $0.id == id }) { questions[i].done.toggle(); persistQuestions() }
    }

    func deleteQuestion(_ id: String) { questions.removeAll { $0.id == id }; persistQuestions() }

    private func persistQuestions() { do { try store.saveQuestions(questions) } catch { show(error) } }

    // MARK: settings

    func saveSettings(_ s: AhiruSettings) {
        settings = s
        do { try store.saveSettings(s) } catch { show(error) }
        Task { await refreshStatus() }
    }

    func revealData() { NSWorkspace.shared.activateFileViewerSelecting([store.root]) }
}
