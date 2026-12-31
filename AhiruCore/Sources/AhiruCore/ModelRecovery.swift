// The rules for noticing that the local model is stuck, and for restarting Ollama without
// touching anything that isn't Ollama's. The app does the actual stopping and starting.
import Foundation

/// How a wait for the model looks to the student.
public enum ModelWait: Equatable, Sendable {
    case working, slow, stuck, restarting

    /// Seconds since the model last produced anything.
    public static let slowAfter: TimeInterval = 30
    public static let stuckAfter: TimeInterval = 150

    public static func phase(quiet: TimeInterval, restarting: Bool) -> ModelWait {
        restarting ? .restarting : quiet >= stuckAfter ? .stuck : quiet >= slowAfter ? .slow : .working
    }
}

/// What to tell the student about a reply or review that didn't finish.
public struct Interruption: Equatable, Sendable {
    public var message: String
    /// Restarting Ollama is likely to help, and a restart should retry this.
    public var offerRestart: Bool

    public init(_ error: Error, restarting: Bool) {
        if error is CancellationError {
            message = restarting ? "Restarting Ollama interrupted this. Nothing you wrote is lost." : "You stopped this reply."
            offerRestart = restarting
        } else {
            let kind = (error as? LLMError)?.kind
            message = error.localizedDescription
            offerRestart = kind == .unreachable || kind == .stalled
        }
    }
}

public struct ProcessRow: Hashable, Sendable {
    public var pid: Int32, parent: Int32, command: String
    public init(pid: Int32, parent: Int32, command: String) { self.pid = pid; self.parent = parent; self.command = command }
}

/// Reads the output of `ps -axww -o pid=,ppid=,command=`.
public func parseProcessList(_ ps: String) -> [ProcessRow] {
    ps.split(separator: "\n").compactMap { line in
        let f = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
        guard f.count == 3, let pid = Int32(f[0]), let parent = Int32(f[1]) else { return nil }
        return ProcessRow(pid: pid, parent: parent, command: f[2].trimmingCharacters(in: .whitespaces))
    }
}

/// Ollama's server and the model runners that belong to it. Newer versions call the runner
/// `llama-server`, a name other apps use too, so one only counts as Ollama's when an
/// `ollama serve` process started it.
public struct OllamaProcesses: Equatable, Sendable {
    public var servers: [ProcessRow]
    public var runners: [ProcessRow]

    public init(in rows: [ProcessRow]) {
        let servers = rows.filter { $0.command.contains(#/^(?:\S*/)?ollama serve(?:\s|$)/#) }
        let ids = Set(servers.map(\.pid))
        self.servers = servers
        runners = rows.filter {
            $0.command.contains(#/^(?:\S*/)?ollama runner(?:\s|$)/#)
                || (ids.contains($0.parent) && $0.command.contains(#/(?:^|/)llama-server(?:\s|$)/#))
        }
    }

    /// The copy of Ollama that was serving, when its full path is known.
    public var serverBinary: String? {
        servers.lazy.compactMap { $0.command.split(separator: " ").first.map(String.init) }.first { $0.hasPrefix("/") }
    }

    /// Which of these are still running in a newer list, plus any that Ollama has started since.
    /// A process number that now belongs to something else doesn't count.
    public func remaining(in now: [ProcessRow]) -> [ProcessRow] {
        let known = Set((servers + runners).map { "\($0.pid) \($0.command)" })
        let current = OllamaProcesses(in: now)
        let new = Set(current.servers + current.runners)
        return now.filter { known.contains("\($0.pid) \($0.command)") || new.contains($0) }
    }
}
