import Foundation

// PROVIDER 1 — OpenAI-compatible SSE streaming client (REQ-CHAT-01).
//
// Works against any OpenAI-shaped endpoint: the default LAN vLLM at
// http://192.168.1.209:9000/v1 (models verified live 2026-12-11:
// coding-default, qwen38, qwen4-35b-nvfp4), and equally LM Studio,
// Ollama's OpenAI shim, or a future cloud adapter's base URL.
// This is the only place shiibby opens a socket (docs/folder-structure.md).
//
// Wire format:
//   POST {endpoint}/chat/completions
//   body: {"model": ..., "messages": [{"role":"user","content":...}], "stream": true}
//   response: SSE lines "data: {json}" with choices[0].delta.content chunks
//   until "data: [DONE]".
// Probe (REQ-CHAT-02): GET {endpoint}/models — cheap, no model call.
//
// Streaming is incremental: a URLSessionDataDelegate parses "data:" lines
// as bytes arrive, so chunks reach the bubble while the model is still
// generating (never buffer-then-dump).

final class OpenAICompatible: ChatProvider, ConfigurableProvider {

    let id = ChatProviderID.openAICompatible
    let displayName = "OpenAI-compatible"
    let kind: ProviderKind = .local

    /// REQ-CHAT-02: 2 s probe timeout for /v1/models.
    static let defaultProbeTimeout: TimeInterval = 2.0
    /// Generous ceiling for a full streamed completion.
    static let sendTimeout: TimeInterval = 120.0

    private let probeTimeout: TimeInterval

    // Per-provider config pushed by the registry (endpoint + model for probes).
    private let configLock = NSLock()
    private var config = ProviderConfig()

    // In-flight send state so cancel() can tear down task + session.
    private let sendLock = NSLock()
    private var currentSession: URLSession?
    private var currentTask: URLSessionTask?

    init(probeTimeout: TimeInterval = OpenAICompatible.defaultProbeTimeout) {
        self.probeTimeout = probeTimeout
    }

    // MARK: - ConfigProvider seam

    func updateConfig(_ config: ProviderConfig) {
        configLock.lock()
        self.config = config
        configLock.unlock()
    }

    /// Synchronous config snapshot — keeps NSLock out of async contexts.
    private func snapshotConfig() -> ProviderConfig {
        configLock.lock()
        defer { configLock.unlock() }
        return config
    }

    private func effectiveConfig(_ requestConfig: ProviderConfig) -> ProviderConfig {
        // Request config wins when it carries values; fall back to the
        // registry-pushed config, then to schema defaults.
        var cfg = requestConfig
        if cfg.endpoint.isEmpty {
            configLock.lock()
            let pushed = config
            configLock.unlock()
            if !pushed.endpoint.isEmpty { cfg.endpoint = pushed.endpoint }
        }
        if cfg.endpoint.isEmpty { cfg.endpoint = ProviderConfig().endpoint }
        if cfg.model.isEmpty {
            configLock.lock()
            let pushed = config
            configLock.unlock()
            cfg.model = pushed.model.isEmpty ? "qwen38" : pushed.model
        }
        return cfg
    }

    // MARK: - ChatProvider

    /// GET {endpoint}/models, 2 s timeout, no model call (REQ-CHAT-02).
    func probe() async -> Bool {
        let endpoint = snapshotConfig().endpoint
        let baseURL = endpoint.isEmpty ? ProviderConfig().endpoint : endpoint
        guard let url = URL(string: baseURL + "/models") else { return false }
        var request = URLRequest(url: url)
        request.timeoutInterval = probeTimeout
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { return false }
            if (200..<300).contains(http.statusCode) {
                // Healthy: JSON body with a "data" array of models.
                if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   json["data"] != nil {
                    return true
                }
                return true
            }
            // 4xx still proves the endpoint is up (reachable ≠ authorized);
            // 5xx means the server itself is unhappy.
            return http.statusCode < 500
        } catch {
            return false
        }
    }

    /// Stream one turn from {endpoint}/chat/completions.
    func send(_ request: ChatRequest) -> AsyncStream<ChatEvent> {
        let (stream, continuation) = AsyncStream<ChatEvent>.makeStream()

        let cfg = effectiveConfig(request.config)
        let model = cfg.model

        guard let url = URL(string: cfg.endpoint + "/chat/completions") else {
            continuation.yield(.error("invalid endpoint URL: \(cfg.endpoint)"))
            continuation.finish()
            return stream
        }

        let body: [String: Any] = [
            "model": model,
            "messages": [["role": "user", "content": request.message]],
            "stream": true,
        ]
        guard let httpBody = try? JSONSerialization.data(withJSONObject: body) else {
            continuation.yield(.error("failed to encode chat request"))
            continuation.finish()
            return stream
        }

        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.httpBody = httpBody
        urlRequest.timeoutInterval = OpenAICompatible.sendTimeout

        let delegate = OpenAIStreamDelegate(model: model)
        delegate.onEvent = { event in
            continuation.yield(event)
        }
        delegate.onComplete = { [weak self] in
            continuation.finish()
            self?.teardownSession()
        }

        let session = URLSession(configuration: .default,
                                 delegate: delegate,
                                 delegateQueue: OperationQueue())
        let task = session.dataTask(with: urlRequest)

        sendLock.lock()
        currentSession = session
        currentTask = task
        sendLock.unlock()

        continuation.onTermination = { [weak self] _ in
            self?.cancel()
        }

        task.resume()
        return stream
    }

    /// Tear down the in-flight task (Esc / click-away / registry fallback).
    func cancel() {
        sendLock.lock()
        let task = currentTask
        let session = currentSession
        currentTask = nil
        currentSession = nil
        sendLock.unlock()

        task?.cancel()
        session?.invalidateAndCancel()
    }

    private func teardownSession() {
        sendLock.lock()
        let session = currentSession
        currentSession = nil
        currentTask = nil
        sendLock.unlock()
        session?.finishTasksAndInvalidate()
    }
}

// MARK: - Incremental SSE parser (URLSessionDataDelegate)

/// Parses "data: {json}" SSE lines as bytes arrive. Emits:
///   .thinking            once, when response headers land
///   .chunk(String)       per choices[0].delta.content
///   .done(sessionId:nil) on [DONE] or stream end (meta: model + finishReason)
///   .error(String)       on transport/HTTP failure
final class OpenAIStreamDelegate: NSObject, URLSessionDataDelegate {

    let model: String
    var onEvent: ((ChatEvent) -> Void)?
    var onComplete: (() -> Void)?

    private var buffer = Data()          // bytes not yet split into lines
    private var sawThinking = false
    private var sawDone = false
    private var finishReason: String?
    private var finished = false
    private let lock = NSLock()

    init(model: String) {
        self.model = model
    }

    func urlSession(_ session: URLSession,
                    dataTask: URLSessionDataTask,
                    didReceive response: URLResponse) async -> URLSession.ResponseDisposition {
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            emitError("HTTP \(http.statusCode)")
            return .cancel
        }
        emitThinkingOnce()
        return .allow
    }

    func urlSession(_ session: URLSession,
                    dataTask: URLSessionDataTask,
                    didReceive data: Data) {
        buffer.append(data)
        // Split into complete lines; keep the trailing partial line.
        while let range = buffer.firstIndex(of: 0x0A) { // \n
            let lineData = buffer.subdata(in: buffer.startIndex..<range)
            buffer.removeSubrange(buffer.startIndex...range)
            if let line = String(data: lineData, encoding: .utf8) {
                handleLine(line)
            }
        }
    }

    func urlSession(_ session: URLSession,
                    task: URLSessionTask,
                    didCompleteWithError error: Error?) {
        // Flush any trailing line without a final newline.
        if !buffer.isEmpty, let line = String(data: buffer, encoding: .utf8) {
            handleLine(line)
            buffer.removeAll()
        }
        lock.lock()
        let alreadyErrored = finished
        lock.unlock()
        if !alreadyErrored {
            if let error = error {
                let nsError = error as NSError
                let cancelled = nsError.domain == NSURLErrorDomain
                    && nsError.code == NSURLErrorCancelled
                if !cancelled {
                    emitError("network error: \(error.localizedDescription)")
                }
            } else if !sawDone {
                // Stream ended without [DONE] — treat what we got as final.
                emitDone()
            }
        }
        onComplete?()
    }

    // MARK: parsing

    private func handleLine(_ rawLine: String) {
        let line = rawLine.trimmingCharacters(in: .whitespaces)
        guard line.hasPrefix("data:") else { return }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        if payload == "[DONE]" {
            sawDone = true
            emitDone()
            return
        }
        guard let jsonData = payload.data(using: .utf8),
              let json = (try? JSONSerialization.jsonObject(with: jsonData)) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let first = choices.first else { return }
        if let delta = first["delta"] as? [String: Any],
           let content = delta["content"] as? String, !content.isEmpty {
            emitThinkingOnce()
            onEvent?(.chunk(content))
        }
        if let reason = first["finish_reason"] as? String {
            finishReason = reason
        }
    }

    private func emitThinkingOnce() {
        lock.lock()
        if sawThinking {
            lock.unlock()
            return
        }
        sawThinking = true
        lock.unlock()
        onEvent?(.thinking)
    }

    private func emitDone() {
        lock.lock()
        if finished {
            lock.unlock()
            return
        }
        finished = true
        lock.unlock()
        var meta: [String: String] = ["model": model]
        if let reason = finishReason { meta["finishReason"] = reason }
        onEvent?(.done(sessionId: nil, meta: meta))
    }

    private func emitError(_ message: String) {
        lock.lock()
        if finished {
            lock.unlock()
            return
        }
        finished = true
        lock.unlock()
        onEvent?(.error(message))
    }
}