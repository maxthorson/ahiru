// Talks to a model running on this Mac through Ollama. Nothing leaves the machine.
// (Cloud models are planned as an explicit opt-in; see README.)
import Foundation

public struct LLMError: LocalizedError, Sendable {
    public var message: String
    public var hint: String = ""
    public init(_ message: String, hint: String = "") { self.message = message; self.hint = hint }
    public var errorDescription: String? { hint.isEmpty ? message : "\(message) \(hint)" }
}

public struct ProviderInfo: Sendable, Hashable {
    public var label: String
    public var model: String
    public var local: Bool
}

public struct ProviderStatus: Sendable {
    public var ok: Bool
    public var models: [String]
    public var message: String
    public var hint: String
}

public struct ChatMessage: Codable, Sendable {
    public var role: String
    public var content: String
    public init(role: String, content: String) { self.role = role; self.content = content }
}

public final class OllamaClient: @unchecked Sendable {
    public var baseURL: URL
    public var model: String
    private let session: URLSession

    public init(settings: AhiruSettings) {
        baseURL = URL(string: settings.ollamaUrl) ?? URL(string: "http://127.0.0.1:11434")!
        model = settings.ollamaModel
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 600
        cfg.timeoutIntervalForResource = 3600
        session = URLSession(configuration: cfg)
    }

    public var provider: ProviderInfo { ProviderInfo(label: "\(model) (on this Mac)", model: model, local: true) }

    public func status() async -> ProviderStatus {
        do {
            var req = URLRequest(url: baseURL.appendingPathComponent("api/tags"))
            req.timeoutInterval = 2
            let (data, _) = try await session.data(for: req)
            struct Tags: Decodable { struct M: Decodable { let name: String }; let models: [M] }
            let names = try JSONDecoder().decode(Tags.self, from: data).models.map(\.name)
            let has = names.contains(model)
            return ProviderStatus(ok: has, models: names,
                                  message: has ? "Ready" : "Ollama is running, but the model \"\(model)\" isn’t installed.",
                                  hint: has ? "" : "Run: ollama pull \(model), or pick an installed model in Settings.")
        } catch {
            return ProviderStatus(ok: false, models: [], message: "Ollama isn’t running.", hint: "Open the Ollama app, or run: ollama serve")
        }
    }

    /// Rough token estimate so the local model gets a big enough context window.
    static func contextFor(chars: Int) -> Int {
        let needed = Double(chars) / 3.2 + 3000
        return min(65536, max(8192, Int((needed / 4096).rounded(.up)) * 4096))
    }

    /// Stream a chat completion. Each yielded string is a piece of the reply.
    public func stream(system: String, messages: [ChatMessage], think: Bool = false, format: [String: Any]? = nil) -> AsyncThrowingStream<String, Error> {
        let chars = system.count + messages.reduce(0) { $0 + $1.content.count }
        var body: [String: Any] = [
            "model": model, "stream": true, "think": think, "keep_alive": "30m",
            "options": ["num_ctx": Self.contextFor(chars: chars), "temperature": 0.5],
            "messages": [["role": "system", "content": system]] + messages.map { ["role": $0.role, "content": $0.content] },
        ]
        if let format { body["format"] = format }
        var req = URLRequest(url: baseURL.appendingPathComponent("api/chat"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        let session = self.session
        let model = self.model

        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let (bytes, response) = try await session.bytes(for: req)
                    if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                        var text = ""
                        for try await line in bytes.lines { text += line }
                        throw LLMError("Ollama error: \(text.prefix(200))", hint: http.statusCode == 404 ? "Run: ollama pull \(model)" : "")
                    }
                    for try await line in bytes.lines {
                        guard let data = line.data(using: .utf8),
                              let evt = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                        if let err = evt["error"] as? String { throw LLMError("Ollama error: \(err)") }
                        if let msg = evt["message"] as? [String: Any], let d = msg["content"] as? String, !d.isEmpty {
                            continuation.yield(d)
                        }
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish(throwing: CancellationError())
                } catch let e as URLError where e.code == .cannotConnectToHost || e.code == .networkConnectionLost {
                    continuation.finish(throwing: LLMError("Can’t reach Ollama on this Mac.", hint: "Open the Ollama app, or run: ollama serve"))
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func complete(system: String, messages: [ChatMessage], think: Bool = false, format: [String: Any]? = nil) async throws -> String {
        var text = ""
        for try await d in stream(system: system, messages: messages, think: think, format: format) { text += d }
        return text
    }

    /// Get JSON matching a schema. Fast path: instructions only. If that doesn't parse or
    /// validate, retry with thinking on and the schema enforced (slower but reliable).
    public func json(system: String, user: String, schema: [String: Any], validate: ([String: Any]) -> String?) async throws -> [String: Any] {
        let schemaText = String(data: try JSONSerialization.data(withJSONObject: schema, options: [.sortedKeys]), encoding: .utf8) ?? ""
        let instructions = system + "\n\nRespond with ONLY a JSON object (no code fences, no commentary) matching this JSON Schema exactly, using these exact keys:\n" + schemaText
        let msgs = [ChatMessage(role: "user", content: user)]
        if let obj = extractJSON(try await complete(system: instructions, messages: msgs)), validate(obj) == nil { return obj }
        let text = try await complete(system: instructions, messages: msgs, think: true, format: schema)
        guard let obj = extractJSON(text) else { throw LLMError("The local model couldn’t produce a usable result.", hint: "Try again, or pick a different model in Settings.") }
        if let problem = validate(obj) { throw LLMError("The local model’s result was incomplete (\(problem)).", hint: "Try again.") }
        return obj
    }
}

public func extractJSON(_ text: String) -> [String: Any]? {
    let t = text.replacingOccurrences(of: #"```(?:json)?"#, with: "", options: .regularExpression)
    guard let a = t.firstIndex(of: "{"), let b = t.lastIndex(of: "}"), a < b,
          let data = String(t[a...b]).data(using: .utf8) else { return nil }
    return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
}
