import Foundation

// Live integration probe for the chat providers (Phase 4 gate):
//  - probe both providers (vLLM endpoint + hermes CLI)
//  - stream one turn through openai-compatible
//  - two turns through hermes-cli with session resume
// Uses the semaphore+detached-task pattern proven in the unit tests, and
// flushes stdout so progress is visible when redirected to a log.
// Run: build/shiibby-chatlive

func say(_ s: String) { print(s); fflush(stdout) }

/// Run an async body off the main thread and wait up to `timeout`.
private final class LiveBox<T>: @unchecked Sendable { var value: T? }

func runLive<T>(timeout: TimeInterval = 90, _ body: @escaping () async -> T) -> T? {
    let sem = DispatchSemaphore(value: 0)
    let box = LiveBox<T>()
    let task = Task.detached {
        box.value = await body()
        sem.signal()
    }
    let waitResult = sem.wait(timeout: .now() + timeout)
    if waitResult == .timedOut {
        task.cancel()
        return nil
    }
    return box.value
}

@main
struct ChatLive {
    static func main() {
        var settings = ChatSettings()
        settings.enabled = true
        let registry = ProviderRegistry.makeDefault(settings: settings)
        let availability = Availability(registry: registry)

        say("== probing ==")
        let snapshot = runLive(timeout: 30) { await availability.refreshAll() }
        guard let snapshot else { say("PROBE TIMED OUT"); exit(1) }
        for (id, ok) in snapshot.sorted(by: { $0.key < $1.key }) {
            say("  \(id): \(ok ? "AVAILABLE" : "unavailable")")
        }
        registry.updateAvailability(snapshot)

        if snapshot["openai-compatible"] == true {
            say("== vLLM stream ==")
            let text = runLive(timeout: 60) {
                var acc = ""
                for await event in registry.send(ChatRequest(message: "Reply with exactly: PONG-1")) {
                    if case .chunk(let c) = event { acc += c }
                    if case .error(let m) = event { say("  ERROR: \(m)") }
                }
                return acc
            }
            say("  reply: \(text?.prefix(120) ?? "<timeout>")")
        } else {
            say("== vLLM unavailable — skipped ==")
        }

        if snapshot["hermes-cli"] == true {
            say("== hermes-cli turn 1 ==")
            let r1 = runLive(timeout: 60) {
                var acc = ""
                var sid: String?
                for await event in registry.send(ChatRequest(message: "Remember the number 42. Reply with exactly: OK-1")) {
                    if case .chunk(let c) = event { acc += c }
                    if case .done(let s, _) = event { sid = s }
                    if case .error(let m) = event { say("  ERROR: \(m)") }
                }
                return (acc, sid)
            }
            say("  reply: \(r1?.0.prefix(120) ?? "<timeout>")")
            say("  session: \(r1?.1 ?? "nil")")

            if let session = r1?.1 {
                say("== hermes-cli turn 2 (resume) ==")
                let t2 = runLive(timeout: 60) {
                    var acc = ""
                    let req = ChatRequest(message: "What number did I ask you to remember? Reply with just the number.", sessionId: session)
                    for await event in registry.send(req) {
                        if case .chunk(let c) = event { acc += c }
                        if case .error(let m) = event { say("  ERROR: \(m)") }
                    }
                    return acc
                }
                let reply = t2 ?? "<timeout>"
                say("  reply: \(reply.prefix(160))")
                say("  resume-check: \(reply.contains("42") ? "PASS" : "FAIL (no 42)")")
            }
        } else {
            say("== hermes-cli unavailable — skipped ==")
        }

        say("== done ==")
        exit(0)
    }
}
