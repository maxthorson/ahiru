// Local transcription with whisper.cpp (on-device, free, nothing uploaded). If it isn't
// installed, recordings are still kept and a transcript can be attached from elsewhere.
import Foundation

public struct WhisperStatus: Sendable {
    public var ok: Bool
    public var bin: String?
    public var ffmpeg: String?
    public var model: String?
    public var message: String
}

private func findTool(_ names: [String]) -> String? {
    for dir in ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"] {
        for n in names where FileManager.default.isExecutableFile(atPath: "\(dir)/\(n)") { return "\(dir)/\(n)" }
    }
    return nil
}

public func whisperStatus(settings: AhiruSettings, store: Store) -> WhisperStatus {
    let bin = findTool(["whisper-cli", "whisper-cpp"])
    let ffmpeg = findTool(["ffmpeg"])
    var model: String?
    if !settings.whisperModel.isEmpty, FileManager.default.fileExists(atPath: settings.whisperModel) { model = settings.whisperModel }
    if model == nil {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let dirs = [store.modelsDir, home.appendingPathComponent("Ahiru/models"), home.appendingPathComponent(".cache/whisper.cpp"), URL(fileURLWithPath: "/opt/homebrew/share/whisper-cpp")]
        for d in dirs {
            let files = ((try? FileManager.default.contentsOfDirectory(atPath: d.path)) ?? []).filter { $0.hasPrefix("ggml-") && $0.hasSuffix(".bin") }
            // Prefer large-v3-turbo (accurate and fast on Apple silicon).
            if let pick = files.first(where: { $0.contains("large-v3-turbo") }) ?? files.first(where: { $0.contains("small") }) ?? files.first {
                model = d.appendingPathComponent(pick).path; break
            }
        }
    }
    let ok = bin != nil && ffmpeg != nil && model != nil
    let message = ok ? "Local transcription ready (\(URL(fileURLWithPath: model!).lastPathComponent))"
        : bin == nil ? "whisper.cpp isn’t installed, so recordings are saved but not transcribed yet."
        : ffmpeg == nil ? "ffmpeg is missing." : "No whisper model file found."
    return WhisperStatus(ok: ok, bin: bin, ffmpeg: ffmpeg, model: model, message: message)
}

private func run(_ path: String, _ args: [String]) async throws {
    try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let err = Pipe()
        p.standardError = err
        p.standardOutput = FileHandle.nullDevice
        p.terminationHandler = { proc in
            if proc.terminationStatus == 0 { cont.resume() } else {
                let msg = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                cont.resume(throwing: LLMError("\(URL(fileURLWithPath: path).lastPathComponent) failed: \(msg.suffix(300))"))
            }
        }
        do { try p.run() } catch { cont.resume(throwing: error) }
    }
}

/// Transcribe an audio file to WebVTT text.
public func transcribe(audio: URL, settings: AhiruSettings, store: Store) async throws -> String {
    let st = whisperStatus(settings: settings, store: store)
    guard st.ok, let bin = st.bin, let ffmpeg = st.ffmpeg, let model = st.model else { throw LLMError(st.message, hint: "See README → “Turn on local transcription”.") }
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("ahiru-\(newId())")
    try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmp) }
    let wav = tmp.appendingPathComponent("audio.wav").path
    try await run(ffmpeg, ["-y", "-loglevel", "error", "-i", audio.path, "-ar", "16000", "-ac", "1", "-c:a", "pcm_s16le", wav])
    let out = tmp.appendingPathComponent("out").path
    let threads = String(min(8, ProcessInfo.processInfo.activeProcessorCount))
    try await run(bin, ["-m", model, "-f", wav, "-ovtt", "-of", out, "-l", "auto", "-np", "-t", threads])
    return try String(contentsOfFile: out + ".vtt", encoding: .utf8)
}
