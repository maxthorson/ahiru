// Plain-JSON storage in one folder you own (default ~/Ahiru). Every class, study
// session, memory and saved question is a readable file, so deleting your data is
// just deleting files. Same layout the earlier web version used.
import Foundation

public final class Store: @unchecked Sendable {
    public let root: URL
    private let fm = FileManager.default
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return e
    }()
    private let decoder = JSONDecoder()
    private let lock = NSLock()

    public static var defaultRoot: URL {
        if let env = ProcessInfo.processInfo.environment["AHIRU_DATA"], !env.isEmpty { return URL(fileURLWithPath: env) }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Ahiru")
    }

    public init(root: URL = Store.defaultRoot) {
        self.root = root
        for d in ["lectures", "threads", "audio", "models"] {
            try? fm.createDirectory(at: root.appendingPathComponent(d), withIntermediateDirectories: true)
        }
    }

    // MARK: generic file helpers

    private func read<T: Decodable>(_ url: URL, as: T.Type) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        do { return try decoder.decode(T.self, from: data) } catch {
            print("[store] couldn't read \(url.lastPathComponent): \(error)")
            return nil
        }
    }

    private func write<T: Encodable>(_ value: T, to url: URL, protect: Bool = false) throws {
        lock.lock(); defer { lock.unlock() }
        let data = try encoder.encode(value)
        try data.write(to: url, options: protect ? [.atomic, .completeFileProtection] : .atomic) // atomic: never half-written
        if protect { try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path) }
    }

    private static func safe(_ id: String) -> String {
        precondition(id.range(of: "^[A-Za-z0-9_-]{1,64}$", options: .regularExpression) != nil, "bad id \(id)")
        return id
    }

    private func lectureURL(_ id: String) -> URL { root.appendingPathComponent("lectures/\(Self.safe(id)).json") }
    private func threadURL(_ id: String) -> URL { root.appendingPathComponent("threads/\(Self.safe(id)).json") }

    private func all<T: Decodable>(in dir: String, as: T.Type) -> [T] {
        let url = root.appendingPathComponent(dir)
        let files = (try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.compactMap { read($0, as: T.self) }
    }

    // MARK: lectures

    public func lectures() -> [Lecture] {
        all(in: "lectures", as: Lecture.self).sorted { ($0.updatedAt ?? $0.createdAt) > ($1.updatedAt ?? $1.createdAt) }
    }
    public func lecture(_ id: String) -> Lecture? { read(lectureURL(id), as: Lecture.self) }
    @discardableResult public func save(_ l: Lecture) throws -> Lecture {
        var l = l; l.updatedAt = nowISO()
        try write(l, to: lectureURL(l.id)); return l
    }
    public func deleteLecture(_ id: String) {
        removeAudio(id)
        try? fm.removeItem(at: lectureURL(id))
    }

    // MARK: threads

    public func threads() -> [StudyThread] {
        all(in: "threads", as: StudyThread.self).sorted { ($0.updatedAt ?? $0.createdAt) > ($1.updatedAt ?? $1.createdAt) }
    }
    public func thread(_ id: String) -> StudyThread? { read(threadURL(id), as: StudyThread.self) }
    @discardableResult public func save(_ t: StudyThread) throws -> StudyThread {
        var t = t; t.updatedAt = nowISO()
        try write(t, to: threadURL(t.id)); return t
    }
    public func deleteThread(_ id: String) { try? fm.removeItem(at: threadURL(id)) }

    // MARK: memory, questions, settings

    public func memory() -> [MemoryItem] { read(root.appendingPathComponent("memory.json"), as: [MemoryItem].self) ?? [] }
    public func saveMemory(_ items: [MemoryItem]) throws { try write(items, to: root.appendingPathComponent("memory.json")) }

    public func questions() -> [SavedQuestion] { read(root.appendingPathComponent("questions.json"), as: [SavedQuestion].self) ?? [] }
    public func saveQuestions(_ items: [SavedQuestion]) throws { try write(items, to: root.appendingPathComponent("questions.json")) }

    public func settings() -> AhiruSettings { read(root.appendingPathComponent("settings.json"), as: AhiruSettings.self) ?? AhiruSettings() }
    public func saveSettings(_ s: AhiruSettings) throws { try write(s, to: root.appendingPathComponent("settings.json")) }

    // MARK: audio

    /// Where a class's saved recording is.
    public func audioURL(_ l: Lecture) -> URL? { l.audio.map { audioDir.appendingPathComponent($0.fileName(Self.safe(l.id))) } }
    /// A fresh file for a new recording, so it never overwrites one that's already saved.
    public func newAudioURL(_ lectureId: String, ext: String) -> URL {
        audioDir.appendingPathComponent("\(Self.safe(lectureId)).\(newId()).\(ext)")
    }
    /// Removes a class's recordings, including any left behind by a crash.
    public func removeAudio(_ lectureId: String, except keep: URL? = nil) {
        for f in (try? fm.contentsOfDirectory(atPath: audioDir.path)) ?? [] where f.hasPrefix("\(lectureId).") && f != keep?.lastPathComponent {
            try? fm.removeItem(at: audioDir.appendingPathComponent(f))
        }
    }
    /// Removes one recording that was never used.
    public func discardAudio(_ url: URL) { try? fm.removeItem(at: url) }
    private var audioDir: URL { root.appendingPathComponent("audio") }
    public var modelsDir: URL { root.appendingPathComponent("models") }
}
