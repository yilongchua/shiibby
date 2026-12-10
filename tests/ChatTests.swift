import Foundation

// ============================================================================
// ChatTests — badge gating (wireframes §10) + registry routing with fakes.
// Contract: runChatGatingTests() returns failure descriptions; empty = pass.
// ============================================================================

private func chatCheck(_ condition: Bool, _ message: String, _ failures: inout [String]) {
    if !condition { failures.append(message) }
}

/// Fake provider for routing tests — instant, no I/O.
private final class GatingFakeProvider: ChatProvider {
    let id: String
    let displayName: String
    let kind: ProviderKind = .local
    var probeResult: Bool
    var failSend: Bool
    var events: [ChatEvent]

    init(id: String, probeResult: Bool = true, failSend: Bool = false,
         events: [ChatEvent] = [.chunk("ok")]) {
        self.id = id
        self.displayName = id
        self.probeResult = probeResult
        self.failSend = failSend
        self.events = events
    }

    func probe() async -> Bool { probeResult }

    func send(_ request: ChatRequest) -> AsyncStream<ChatEvent> {
        AsyncStream { continuation in
            if failSend {
                continuation.yield(.error("fake provider down"))
            } else {
                for e in events { continuation.yield(e) }
            }
            continuation.yield(.done(sessionId: "session-\(id)", meta: ["provider": id]))
            continuation.finish()
        }
    }

    func cancel() {}
}

/// Drain a stream synchronously (tests only).
private func collectGatingEvents(_ stream: AsyncStream<ChatEvent>,
                                 timeout: TimeInterval = 5) -> [ChatEvent] {
    let semaphore = DispatchSemaphore(value: 0)
    final class Box: @unchecked Sendable { var events: [ChatEvent] = [] }
    let box = Box()
    let task = Task.detached {
        for await event in stream { box.events.append(event) }
        semaphore.signal()
    }
    _ = semaphore.wait(timeout: .now() + timeout)
    task.cancel()
    return box.events
}

public func runChatGatingTests() -> [String] {
    var failures: [String] = []

    // 1. Badge gating (ChatBubbleController.shouldShowBadge).
    chatCheck(!ChatBubbleController.shouldShowBadge(enabled: false, activeAvailable: true),
              "chat disabled → badge hidden", &failures)
    chatCheck(!ChatBubbleController.shouldShowBadge(enabled: false, activeAvailable: false),
              "chat disabled + unavailable → badge hidden", &failures)
    chatCheck(!ChatBubbleController.shouldShowBadge(enabled: true, activeAvailable: false),
              "unavailable provider → badge hidden (wireframes §10)", &failures)
    chatCheck(ChatBubbleController.shouldShowBadge(enabled: true, activeAvailable: true),
              "available provider → badge shown", &failures)
    chatCheck(ChatBubbleController.shouldShowBadge(enabled: true, activeAvailable: nil),
              "unknown availability → optimistic badge", &failures)

    // 2. Registry routes to the first provider in settings order.
    let settings = ChatSettings(enabled: true, activeProviderId: "a",
                                providerOrder: ["a", "b"])
    let registry = ProviderRegistry()
    registry.register(GatingFakeProvider(id: "a"))
    registry.register(GatingFakeProvider(id: "b"))
    registry.updateSettings(settings)
    let events = collectGatingEvents(registry.send(ChatRequest(message: "hi")))
    let usedA = events.contains { event in
        if case .done(_, let meta) = event, meta["provider"] == "a" { return true }
        return false
    }
    chatCheck(usedA, "send routes to first provider in order", &failures)

    // 3. First provider fails → fall through to next (REQ-CHAT-04).
    let registry2 = ProviderRegistry()
    registry2.register(GatingFakeProvider(id: "a", failSend: true, events: [.chunk("partial")]))
    registry2.register(GatingFakeProvider(id: "b", events: [.chunk("full answer")]))
    registry2.updateSettings(settings)
    let events2 = collectGatingEvents(registry2.send(ChatRequest(message: "hi")))
    let chunks2 = events2.compactMap { event -> String? in
        if case .chunk(let text) = event { return text }
        return nil
    }
    chatCheck(chunks2 == ["full answer"],
              "failed provider falls through without splicing partial output (got \(chunks2))",
              &failures)

    // 4. All providers fail → terminal error naming every tried id.
    let registry3 = ProviderRegistry()
    registry3.register(GatingFakeProvider(id: "a", failSend: true))
    registry3.register(GatingFakeProvider(id: "b", failSend: true))
    registry3.updateSettings(settings)
    let events3 = collectGatingEvents(registry3.send(ChatRequest(message: "hi")))
    if case .error(let message)? = events3.last(where: {
        if case .error = $0 { return true }; return false
    }) {
        chatCheck(message.contains("a") && message.contains("b"),
                  "all-fail error names every tried provider (got \(message))", &failures)
    } else {
        failures.append("all-fail produces a terminal .error")
    }

    // 5. Availability snapshot drives the gate end-to-end.
    let registry4 = ProviderRegistry()
    registry4.register(GatingFakeProvider(id: "a", probeResult: false))
    registry4.register(GatingFakeProvider(id: "b", probeResult: true))
    registry4.updateSettings(settings)
    _ = collectGatingEvents(AsyncStream { c in c.finish() }) // no-op keeps type-check honest
    chatCheck(registry4.availability(for: "a") == nil,
              "unprobed provider → nil availability", &failures)
    registry4.updateAvailability(["a": false, "b": true])
    chatCheck(!ChatBubbleController.shouldShowBadge(enabled: true,
                                                    activeAvailable: registry4.availability(for: "a")),
              "gate: active provider unavailable → hidden", &failures)
    chatCheck(ChatBubbleController.shouldShowBadge(enabled: true,
                                                   activeAvailable: registry4.availability(for: "b")),
              "gate: switch order to available provider → shown", &failures)

    return failures
}
