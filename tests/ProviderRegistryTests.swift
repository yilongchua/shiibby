import Foundation

// ============================================================================
// ProviderRegistryTests — hermetic unit tests for ProviderRegistry (fallback
// order, provider switching without restart, per-provider session namespacing)
// and Availability (probe caching + hard timeout), using fake providers only.
//
// Contract: runProviderRegistryTests() returns failure descriptions;
// empty array = all pass. No XCTest, no network, no AppKit, no real CLI.
// ============================================================================

// MARK: - Self-contained harness (private = file-scoped, no cross-file clashes)

private final class Box<T>: @unchecked Sendable {
    var value: T?
}

/// Run an async body off the calling thread and wait up to `timeout`.
private func runAsync<T>(timeout: TimeInterval = 15,
                         _ body: @escaping () async -> T) -> T? {
    let semaphore = DispatchSemaphore(value: 0)
    let box = Box<T>()
    _ = Task.detached {
        box.value = await body()
        semaphore.signal()
    }
    _ = semaphore.wait(timeout: .now() + timeout)
    return box.value
}

/// Consume a stream to completion and return its events (nil = timeout).
private func collectEvents(_ stream: AsyncStream<ChatEvent>,
                           timeout: TimeInterval = 15) -> [ChatEvent]? {
    runAsync(timeout: timeout) {
        var events: [ChatEvent] = []
        for await event in stream {
            events.append(event)
        }
        return events
    }
}

private func check(_ condition: Bool, _ message: String,
                   failures: inout [String]) {
    if !condition { failures.append(message) }
}

/// Takes optionals so both `checkEqual(maybeValue, plainValue, ...)` and
/// `checkEqual(maybeValue, nil, ...)` compile without casts.
private func checkEqual<T: Equatable>(_ actual: T?, _ expected: T?,
                                      _ label: String,
                                      failures: inout [String]) {
    if actual != expected {
        failures.append("\(label): expected \(String(describing: expected)), got \(String(describing: actual))")
    }
}

// MARK: - Fake providers (instant, scripted, no I/O)

/// Scripted provider: replays `scriptedEvents` on send, or hangs until
/// cancel() finishes the stream (mirrors real providers' cancel teardown).
private final class FakeProvider: ChatProvider {
    let id: String
    var kind: ProviderKind = .local
    var displayName: String { id }

    var probeResult = true
    var scriptedEvents: [ChatEvent] = []
    var hangOnSend = false

    private let lock = NSLock()
    private var _sendCount = 0
    private var _cancelCount = 0
    private var _lastRequestSessionId: String?
    private var continuation: AsyncStream<ChatEvent>.Continuation?

    init(id: String) {
        self.id = id
    }

    var sendCount: Int { lock.lock(); defer { lock.unlock() }; return _sendCount }
    var cancelCount: Int { lock.lock(); defer { lock.unlock() }; return _cancelCount }
    var lastRequestSessionId: String? {
        lock.lock(); defer { lock.unlock() }
        return _lastRequestSessionId
    }

    func probe() async -> Bool { probeResult }

    func send(_ request: ChatRequest) -> AsyncStream<ChatEvent> {
        lock.lock()
        _sendCount += 1
        _lastRequestSessionId = request.sessionId
        lock.unlock()

        let (stream, cont) = AsyncStream<ChatEvent>.makeStream()
        lock.lock()
        continuation = cont
        lock.unlock()

        if !hangOnSend {
            for event in scriptedEvents {
                cont.yield(event)
            }
            cont.finish()
        }
        return stream
    }

    func cancel() {
        lock.lock()
        _cancelCount += 1
        let cont = continuation
        continuation = nil
        lock.unlock()
        cont?.finish()   // real providers finish the stream on cancel too
    }
}

/// Configurable fake: records every updateConfig push (registry → provider
/// config flow happens through the protocol cast, never a name switch).
private final class FakeConfigurableProvider: ChatProvider, ConfigurableProvider {
    let id: String
    var kind: ProviderKind = .local
    var displayName: String { id }

    private let lock = NSLock()
    private var _receivedConfigs: [ProviderConfig] = []

    init(id: String) {
        self.id = id
    }

    var receivedConfigs: [ProviderConfig] {
        lock.lock(); defer { lock.unlock() }
        return _receivedConfigs
    }

    func updateConfig(_ config: ProviderConfig) {
        lock.lock()
        _receivedConfigs.append(config)
        lock.unlock()
    }

    func probe() async -> Bool { true }

    func send(_ request: ChatRequest) -> AsyncStream<ChatEvent> {
        let (stream, cont) = AsyncStream<ChatEvent>.makeStream()
        cont.yield(.done(sessionId: nil, meta: [:]))
        cont.finish()
        return stream
    }

    func cancel() {}
}

/// Probe fake for Availability: instant yes/no, optional artificial delay.
private final class FakeProbeProvider: ChatProvider {
    let id: String
    var kind: ProviderKind = .local
    var displayName: String { id }

    let result: Bool
    let delaySeconds: TimeInterval

    init(id: String, result: Bool, delaySeconds: TimeInterval = 0) {
        self.id = id
        self.result = result
        self.delaySeconds = delaySeconds
    }

    func probe() async -> Bool {
        if delaySeconds > 0 {
            try? await Task.sleep(nanoseconds: UInt64(delaySeconds * 1_000_000_000))
        }
        return result
    }

    func send(_ request: ChatRequest) -> AsyncStream<ChatEvent> {
        let (stream, cont) = AsyncStream<ChatEvent>.makeStream()
        cont.finish()
        return stream
    }

    func cancel() {}
}

// MARK: - Fixtures

private let testSettings = ChatSettings(
    enabled: true,
    activeProviderId: "fake-a",
    providerOrder: ["fake-a", "fake-b"],
    configs: [:])

private func failingProvider(_ id: String) -> FakeProvider {
    let provider = FakeProvider(id: id)
    provider.scriptedEvents = [.error("\(id) is down")]
    return provider
}

private func healthyProvider(_ id: String, sessionId: String? = nil) -> FakeProvider {
    let provider = FakeProvider(id: id)
    provider.scriptedEvents = [
        .thinking,
        .chunk("answer from \(id)"),
        .done(sessionId: sessionId, meta: ["model": "fake"]),
    ]
    return provider
}

// MARK: - Entry point

public func runProviderRegistryTests() -> [String] {
    var failures: [String] = []
    testFallbackFirstFailsSecondUsed(failures: &failures)
    testFallbackBothFailTerminalError(failures: &failures)
    testKnownUnavailableSkipped(failures: &failures)
    testAllProvidersKnownUnavailable(failures: &failures)
    testProviderSwitchReroutesWithoutRestart(failures: &failures)
    testSessionNamespacing(failures: &failures)
    testMidStreamErrorDoesNotSplice(failures: &failures)
    testActiveProviderResolutionUnknownId(failures: &failures)
    testCandidateOrder(failures: &failures)
    testCancelInFlightTurn(failures: &failures)
    testEmptyRegistryEmitsError(failures: &failures)
    testRegisterPushesConfig(failures: &failures)
    testUpdateSettingsPushesConfigs(failures: &failures)
    testAvailabilityRefreshAllSnapshot(failures: &failures)
    testAvailabilityProbeTimeout(failures: &failures)
    testAvailabilityStatusNilBeforeProbe(failures: &failures)
    return failures
}

// MARK: - Fallback order (REQ-CHAT-05)

private func testFallbackFirstFailsSecondUsed(failures: inout [String]) {
    let a = failingProvider("fake-a")
    let b = healthyProvider("fake-b")
    let registry = ProviderRegistry(settings: testSettings)
    registry.register(a)
    registry.register(b)

    let events = collectEvents(registry.send(ChatRequest(message: "hi")))
    let expected: [ChatEvent]? = [
        .thinking,
        .chunk("answer from fake-b"),
        .done(sessionId: nil, meta: ["model": "fake"]),
    ]
    checkEqual(events, expected,
               "first provider fails before output → second answers, error stays silent",
               failures: &failures)
    checkEqual(a.sendCount, 1, "first provider was attempted", failures: &failures)
    checkEqual(b.sendCount, 1, "second provider answered", failures: &failures)
}

private func testFallbackBothFailTerminalError(failures: inout [String]) {
    let a = failingProvider("fake-a")
    let b = failingProvider("fake-b")
    let registry = ProviderRegistry(settings: testSettings)
    registry.register(a)
    registry.register(b)

    let events = collectEvents(registry.send(ChatRequest(message: "hi")))
    checkEqual(events?.count, 1, "exactly one terminal event", failures: &failures)
    if let first = events?.first, case let .error(message) = first {
        check(message.contains("no provider could answer"),
              "terminal error says no provider could answer", failures: &failures)
    } else {
        failures.append("both fail: expected terminal .error, got \(String(describing: events?.first))")
    }
}

private func testKnownUnavailableSkipped(failures: inout [String]) {
    let a = failingProvider("fake-a")
    let b = healthyProvider("fake-b")
    let registry = ProviderRegistry(settings: testSettings)
    registry.register(a)
    registry.register(b)
    registry.updateAvailability(["fake-a": false])   // probe said: down

    let events = collectEvents(registry.send(ChatRequest(message: "hi")))
    checkEqual(events?.count, 3, "healthy provider's stream passes through", failures: &failures)
    checkEqual(a.sendCount, 0, "known-unavailable provider is skipped, not attempted",
               failures: &failures)
    checkEqual(b.sendCount, 1, "healthy provider answers", failures: &failures)
}

private func testAllProvidersKnownUnavailable(failures: inout [String]) {
    let a = healthyProvider("fake-a")
    let b = healthyProvider("fake-b")
    let registry = ProviderRegistry(settings: testSettings)
    registry.register(a)
    registry.register(b)
    registry.updateAvailability(["fake-a": false, "fake-b": false])

    let events = collectEvents(registry.send(ChatRequest(message: "hi")))
    checkEqual(events?.count, 1, "one terminal error when everything is down",
               failures: &failures)
    checkEqual(a.sendCount, 0, "down provider never attempted", failures: &failures)
    checkEqual(b.sendCount, 0, "down provider never attempted (2)", failures: &failures)
}

// MARK: - Provider switching without restart (REQ-CHAT-05)

private func testProviderSwitchReroutesWithoutRestart(failures: inout [String]) {
    let a = failingProvider("fake-a")
    let b = healthyProvider("fake-b")
    var settings = testSettings
    let registry = ProviderRegistry(settings: settings)
    registry.register(a)
    registry.register(b)

    // Turn 1: active is fake-a (down) → falls back to fake-b.
    _ = collectEvents(registry.send(ChatRequest(message: "one")))
    checkEqual(b.sendCount, 1, "turn 1 answered via fallback", failures: &failures)

    // User switches the active provider in Settings — same registry, no restart.
    settings.activeProviderId = "fake-b"
    registry.updateSettings(settings)

    // Turn 2: fake-b answers directly; fake-a is never touched again.
    let events = collectEvents(registry.send(ChatRequest(message: "two")))
    checkEqual(events?.count, 3, "turn 2 streams normally", failures: &failures)
    checkEqual(b.sendCount, 2, "switched provider answers turn 2", failures: &failures)
    checkEqual(a.sendCount, 1, "old active provider not retried after switch",
               failures: &failures)
    checkEqual(registry.activeProvider()?.id, "fake-b",
               "activeProvider() resolves the new setting", failures: &failures)
}

// MARK: - Session namespacing (REQ-CHAT-03)

private func testSessionNamespacing(failures: inout [String]) {
    let oai = FakeProvider(id: ChatProviderID.openAICompatible)
    oai.scriptedEvents = [.done(sessionId: nil, meta: [:])]
    let hermes = FakeProvider(id: ChatProviderID.hermesCLI)
    hermes.scriptedEvents = [.done(sessionId: "local-xyz789", meta: [:])]

    var settings = ChatSettings(
        enabled: true,
        activeProviderId: ChatProviderID.hermesCLI,
        providerOrder: [ChatProviderID.openAICompatible, ChatProviderID.hermesCLI],
        configs: [:])
    let registry = ProviderRegistry(settings: settings)
    registry.register(oai)
    registry.register(hermes)

    // Turn 1 on hermes: new conversation (no stored session id yet).
    _ = collectEvents(registry.send(ChatRequest(message: "first")))
    checkEqual(hermes.lastRequestSessionId, nil,
               "first hermes turn starts with no session id", failures: &failures)
    checkEqual(registry.storedSessionId(for: ChatProviderID.hermesCLI), "local-xyz789",
               "hermes session id stored under hermes-cli", failures: &failures)

    // Turn 2 on hermes: resumes its own session.
    _ = collectEvents(registry.send(ChatRequest(message: "second")))
    checkEqual(hermes.lastRequestSessionId, "local-xyz789",
               "hermes resumes its own session id", failures: &failures)

    // Switch to openai-compatible: hermes's session id must NOT be visible.
    settings.activeProviderId = ChatProviderID.openAICompatible
    registry.updateSettings(settings)
    _ = collectEvents(registry.send(ChatRequest(message: "elsewhere")))
    checkEqual(oai.lastRequestSessionId, nil,
               "openai-compatible never sees hermes's session id", failures: &failures)
    checkEqual(registry.storedSessionId(for: ChatProviderID.openAICompatible), nil,
               "openai-compatible has no stored session (done carried none)",
               failures: &failures)
    checkEqual(registry.storedSessionId(for: ChatProviderID.hermesCLI), "local-xyz789",
               "hermes session survives the switch", failures: &failures)

    // "New conversation" drops sessions per provider.
    registry.resetSessions(for: ChatProviderID.hermesCLI)
    checkEqual(registry.storedSessionId(for: ChatProviderID.hermesCLI), nil,
               "resetSessions(for:) drops one provider's session", failures: &failures)
    registry.resetSessions()
    checkEqual(registry.storedSessionId(for: ChatProviderID.openAICompatible), nil,
               "resetSessions() drops all", failures: &failures)
}

// MARK: - Mid-stream failure discipline

private func testMidStreamErrorDoesNotSplice(failures: inout [String]) {
    let a = FakeProvider(id: "fake-a")
    a.scriptedEvents = [.chunk("partial answer"), .error("connection lost")]
    let b = healthyProvider("fake-b")
    let registry = ProviderRegistry(settings: testSettings)
    registry.register(a)
    registry.register(b)

    let events = collectEvents(registry.send(ChatRequest(message: "hi")))
    checkEqual(events?.count, 2, "partial chunk + honest error, nothing else",
               failures: &failures)
    if let first = events?[0], case let .chunk(text) = first {
        checkEqual(text, "partial answer", "partial output streamed through", failures: &failures)
    } else {
        failures.append("mid-stream: expected .chunk first, got \(String(describing: events?.first))")
    }
    if let last = events?.last, case let .error(message) = last {
        check(message.contains("failed mid-stream"), "error says mid-stream failure",
              failures: &failures)
    } else {
        failures.append("mid-stream: expected terminal .error, got \(String(describing: events?.last))")
    }
    checkEqual(b.sendCount, 0,
               "no splicing: second provider NOT started after partial output",
               failures: &failures)
}

// MARK: - Resolution + cancellation

private func testActiveProviderResolutionUnknownId(failures: inout [String]) {
    let a = healthyProvider("fake-a")
    let b = healthyProvider("fake-b")
    var settings = testSettings
    settings.activeProviderId = "does-not-exist"
    let registry = ProviderRegistry(settings: settings)
    registry.register(a)
    registry.register(b)

    checkEqual(registry.activeProvider()?.id, "fake-a",
               "unknown active id falls back to first candidate", failures: &failures)

    // And send() still works with a bad setting (never blocks chat).
    let events = collectEvents(registry.send(ChatRequest(message: "hi")))
    checkEqual(events?.count, 3, "send works despite unknown active id", failures: &failures)
}

private func testCandidateOrder(failures: inout [String]) {
    let a = FakeProvider(id: "fake-a")
    let b = FakeProvider(id: "fake-b")
    let c = FakeProvider(id: "fake-c")   // registered but not in providerOrder
    let registry = ProviderRegistry(settings: testSettings)
    registry.register(a)
    registry.register(b)
    registry.register(c)

    checkEqual(registry.candidateOrder(), ["fake-a", "fake-b", "fake-c"],
               "active first, then providerOrder, then extras (never invisible)",
               failures: &failures)
    checkEqual(registry.registeredIds, ["fake-a", "fake-b", "fake-c"],
               "registeredIds keeps registration order", failures: &failures)
}

private func testCancelInFlightTurn(failures: inout [String]) {
    let a = FakeProvider(id: "fake-a")
    a.hangOnSend = true
    let registry = ProviderRegistry(settings: testSettings)
    registry.register(a)

    let stream = registry.send(ChatRequest(message: "hi"))
    let semaphore = DispatchSemaphore(value: 0)
    let box = Box<[ChatEvent]>()
    _ = Task.detached {
        var events: [ChatEvent] = []
        for await event in stream {
            events.append(event)
        }
        box.value = events
        semaphore.signal()
    }

    Thread.sleep(forTimeInterval: 0.2)
    registry.cancel()
    _ = semaphore.wait(timeout: .now() + 5)

    let events = box.value
    check(events != nil, "cancel finishes the registry stream", failures: &failures)
    if let events = events {
        checkEqual(events, [], "cancel emits no events", failures: &failures)
    }
    checkEqual(a.cancelCount, 1, "cancel tears down the in-flight provider",
               failures: &failures)
}

private func testEmptyRegistryEmitsError(failures: inout [String]) {
    let registry = ProviderRegistry(settings: testSettings)
    let events = collectEvents(registry.send(ChatRequest(message: "hi")))
    checkEqual(events?.count, 1, "empty registry yields one terminal event",
               failures: &failures)
    if let first = events?.first, case let .error(message) = first {
        check(message.contains("no providers registered"),
              "error says no providers registered", failures: &failures)
    } else {
        failures.append("empty registry: expected .error, got \(String(describing: events?.first))")
    }
}

// MARK: - Config flow through the protocol cast (ground rule 6)

private func testRegisterPushesConfig(failures: inout [String]) {
    var settings = ChatSettings(enabled: true, activeProviderId: "configurable",
                                providerOrder: ["configurable"], configs: [:])
    settings.configs["configurable"] = ProviderConfig(endpoint: "http://first")
    let registry = ProviderRegistry(settings: settings)
    let provider = FakeConfigurableProvider(id: "configurable")
    registry.register(provider)

    checkEqual(provider.receivedConfigs.count, 1,
               "register pushes the per-provider config once", failures: &failures)
    checkEqual(provider.receivedConfigs.last?.endpoint, "http://first",
               "pushed config carries the settings endpoint", failures: &failures)
}

private func testUpdateSettingsPushesConfigs(failures: inout [String]) {
    var settings = ChatSettings(enabled: true, activeProviderId: "configurable",
                                providerOrder: ["configurable"], configs: [:])
    settings.configs["configurable"] = ProviderConfig(endpoint: "http://first")
    let registry = ProviderRegistry(settings: settings)
    let provider = FakeConfigurableProvider(id: "configurable")
    registry.register(provider)

    settings.configs["configurable"] = ProviderConfig(endpoint: "http://second",
                                                      model: "qwen38")
    registry.updateSettings(settings)

    checkEqual(provider.receivedConfigs.count, 2,
               "updateSettings re-pushes configs (no restart needed)",
               failures: &failures)
    checkEqual(provider.receivedConfigs.last?.endpoint, "http://second",
               "latest config wins", failures: &failures)
}

// MARK: - Availability (fake providers only — never the network)

private func testAvailabilityRefreshAllSnapshot(failures: inout [String]) {
    let up = FakeProbeProvider(id: "fake-up", result: true)
    let down = FakeProbeProvider(id: "fake-down", result: false)
    let availability = Availability(providers: [up, down], probeTimeout: 2.0)

    let snapshot = runAsync(timeout: 10) { await availability.refreshAll() }
    checkEqual(snapshot, ["fake-up": true, "fake-down": false],
               "refreshAll returns the fresh snapshot", failures: &failures)
    checkEqual(availability.status(for: "fake-up"), true,
               "status cached per provider", failures: &failures)
    checkEqual(availability.status(for: "fake-down"), false,
               "status cached per provider (2)", failures: &failures)
    check(availability.lastProbed(for: "fake-up") != nil,
               "lastProbed timestamp recorded", failures: &failures)

    // The snapshot pushes straight into the registry (app-delegate pattern).
    let registry = ProviderRegistry(settings: testSettings)
    registry.updateAvailability(snapshot ?? [:])
    checkEqual(registry.availabilitySnapshot(), ["fake-up": true, "fake-down": false],
               "registry accepts the availability snapshot", failures: &failures)
}

private func testAvailabilityProbeTimeout(failures: inout [String]) {
    let hung = FakeProbeProvider(id: "fake-hung", result: true, delaySeconds: 3.0)
    let availability = Availability(providers: [hung], probeTimeout: 0.2)

    let start = Date()
    let result = runAsync(timeout: 5) { await availability.probe(hung) }
    let elapsed = Date().timeIntervalSince(start)

    checkEqual(result, false as Bool?, "hung probe counts as unavailable",
               failures: &failures)
    check(elapsed < 2.0,
          "hard timeout returns promptly (elapsed \(String(format: "%.2f", elapsed))s)",
          failures: &failures)
    checkEqual(availability.status(for: "fake-hung"), false,
               "timeout result is cached", failures: &failures)
}

private func testAvailabilityStatusNilBeforeProbe(failures: inout [String]) {
    let provider = FakeProbeProvider(id: "never", result: true)
    let availability = Availability(providers: [provider])
    checkEqual(availability.status(for: "never"), nil as Bool?,
               "unprobed provider has nil status (unknown, not down)",
               failures: &failures)
    check(availability.lastProbed(for: "never") == nil,
               "no probe timestamp before probing", failures: &failures)
}