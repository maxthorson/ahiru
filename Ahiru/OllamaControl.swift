// Restarting the local model when it gets stuck. Ollama can run two ways on a Mac: the
// Ollama app (menu bar), or `ollama serve` from Homebrew in a terminal. Restart stops
// whichever is running, including any stuck model runners, and starts it again the same
// way. If nothing was running, it prefers the Ollama app when installed.
import AhiruCore
import AppKit

enum OllamaControl {
    static let appBundleID = "com.electron.ollama"
    static let binaryCandidates = ["/opt/homebrew/bin/ollama", "/usr/local/bin/ollama", "/Applications/Ollama.app/Contents/Resources/ollama"]

    struct RestartError: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    static func restart(settings: AhiruSettings) async throws {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: appBundleID)
        let appWasRunning = !apps.isEmpty
        // Look before stopping anything: once the server is gone, its runners can't be told
        // apart from another app's llama-server.
        let running = OllamaProcesses(in: processList())
        let serveWasRunning = !running.servers.isEmpty

        // Stop: ask the app to quit, then end any server and stuck model runners.
        for app in apps { app.terminate() }
        for _ in 0..<20 where apps.contains(where: { !$0.isTerminated }) { try await Task.sleep(for: .milliseconds(250)) }
        for app in apps where !app.isTerminated { app.forceTerminate() }
        for p in running.remaining(in: processList()) { kill(p.pid, SIGTERM) }
        try await Task.sleep(for: .seconds(1))
        // Anything frozen ignores that, so end it for certain.
        let stuck = running.remaining(in: processList())
        for p in stuck { kill(p.pid, SIGKILL) }
        if !stuck.isEmpty { try await Task.sleep(for: .milliseconds(500)) }

        // Start again the same way it was running.
        let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: appBundleID)
        let useApp = appWasRunning || (!serveWasRunning && appURL != nil)
        if useApp, let appURL {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = false
            _ = try await NSWorkspace.shared.openApplication(at: appURL, configuration: config)
        } else if let bin = ([running.serverBinary].compactMap { $0 } + binaryCandidates)
            .first(where: { FileManager.default.isExecutableFile(atPath: $0) }) {
            try startServe(bin, settings: settings)
        } else {
            throw RestartError("Couldn’t find Ollama on this Mac. Install it from ollama.com, or run: brew install ollama")
        }
    }

    /// Start `ollama serve` in the background, logging to ~/Ahiru/logs/ollama.log.
    private static func startServe(_ bin: String, settings: AhiruSettings) throws {
        let logs = Store().root.appendingPathComponent("logs", isDirectory: true)
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        let logURL = logs.appendingPathComponent("ollama.log")
        if !FileManager.default.fileExists(atPath: logURL.path) { FileManager.default.createFile(atPath: logURL.path, contents: nil) }
        let log = try FileHandle(forWritingTo: logURL)
        log.seekToEndOfFile()

        let p = Process()
        p.executableURL = URL(fileURLWithPath: bin)
        p.arguments = ["serve"]
        var env = ProcessInfo.processInfo.environment
        // Serve on the address Ahiru is configured to use.
        if let url = URL(string: settings.ollamaUrl), let host = url.host(), let port = url.port {
            env["OLLAMA_HOST"] = "\(host):\(port)"
        }
        p.environment = env
        p.standardOutput = log
        p.standardError = log
        try p.run()
    }

    private static func processList() -> [ProcessRow] {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/ps")
        p.arguments = ["-axww", "-o", "pid=,ppid=,command="]
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return [] }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return parseProcessList(String(decoding: data, as: UTF8.self))
    }
}
