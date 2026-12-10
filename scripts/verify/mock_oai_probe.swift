import Foundation

// OAI provider verification against the local mock SSE server (127.0.0.1:8765).
// Validates: probe, streaming chunks, thinking event, done event, session
// independence — everything the real vLLM would exercise, deterministically.

func say(_ s: String) { print(s); fflush(stdout) }

final class MBox<T>: @unchecked Sendable { var value: T? }

func runT<T>(timeout: TimeInterval, _ body: @escaping () async -> T) -> T? {
    let sem = DispatchSemaphore(value: 0)
    let box = MBox<T>()
    let task = Task.detached { box.value = await body(); sem.signal() }
    if sem.wait(timeout: .now() + timeout) == .timedOut { task.cancel(); return nil }
    return box.value
}

func runMock() {
    var failures: [String] = []

    // Provider pointed at the mock, config pushed through the registry path.
    let oai = OpenAICompatible()
    var cfg = ProviderConfig()
    cfg.endpoint = "http://127.0.0.1:8765/v1"
    cfg.model = "mock-model"
    oai.updateConfig(cfg)

    // 1. Probe.
    let probed = runT(timeout: 8) { await oai.probe() }
    say("M1 probe: \(probed.map { $0 ? "true" : "false" } ?? "<timeout>")")
    if probed != true { failures.append("probe failed") }

    // 2. Streaming turn.
    let turn = runT(timeout: 15) {
        var acc = ""
        var thinking = false
        var doneMeta: [String: String]?
        var errored: String?
        for await event in oai.send(ChatRequest(message: "PING-MOCK-123", config: cfg)) {
            switch event {
            case .thinking: thinking = true
            case .chunk(let c): acc += c
            case .done(_, let meta): doneMeta = meta
            case .error(let m): errored = m
            }
        }
        return (acc, thinking, doneMeta, errored)
    }
    if let (acc, thinking, doneMeta, errored) = turn {
        say("M2 stream: thinking=\(thinking) done=\(doneMeta != nil) err=\(errored ?? "nil")")
        say("   reply: \(acc)")
        if errored != nil { failures.append("unexpected error: \(errored!)") }
        if !acc.contains("MOCK[mock-model]") { failures.append("model echo missing: \(acc)") }
        if !acc.contains("PING-MOCK-123") { failures.append("message echo missing: \(acc)") }
        if !acc.contains("PONG-MOCK") { failures.append("final chunk missing: \(acc)") }
        if !thinking { failures.append("no .thinking event") }
        if doneMeta == nil { failures.append("no .done event") }
    } else {
        failures.append("stream timed out (15s)")
        say("M2 stream: <TIMEOUT>")
    }

    // 3. Cancel mid-stream must finish the stream quietly (no crash/hang).
    let cancelOK = runT(timeout: 10) {
        let oai2 = OpenAICompatible()
        oai2.updateConfig(cfg)
        var events: [ChatEvent] = []
        let stream = oai2.send(ChatRequest(message: "cancel-test", config: cfg))
        let consumer = Task.detached {
            for await e in stream { events.append(e) }
        }
        try? await Task.sleep(nanoseconds: 150_000_000)
        oai2.cancel()
        _ = await consumer.value
        return events
    }
    say("M3 cancel: \(cancelOK.map { "stream finished with \($0.count) events" } ?? "<HANG>")")
    if cancelOK == nil { failures.append("cancel hung") }

    say("")
    if failures.isEmpty {
        say("MOCK-OAI ALL PASS")
    } else {
        say("MOCK-OAI FAILURES:")
        for f in failures { say("  • \(f)") }
    }
    exit(failures.isEmpty ? 0 : 1)
}

runMock()
