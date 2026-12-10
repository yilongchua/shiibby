import Foundation

// ============================================================================
// HermesCLIProviderTests — hermetic unit tests for PROVIDER 2 (Hermes CLI).
//
// Contract: runHermesCLIProviderTests() returns failure descriptions;
// empty array = all pass. No XCTest, no network, no real `hermes chat`
// invocation, no AppKit. Process spawning goes through the injectable
// `processFactory` seam with NDJSON fixtures; probes only ever touch
// /usr/bin/true, /usr/bin/false, or a nonexistent path.
// ============================================================================

// MARK: - Self-contained harness (private = file-scoped, no cross-file clashes)

private final class Box<T>: @unchecked Sendable {
    var value: T?
}

/// Run an async body off the calling thread and wait up to `timeout`.
/// Task.detached never inherits actor context, so this is safe to call
/// from any thread (including the main thread).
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

// MARK: - Fake process (replays fixtures; never spawns anything)

private final class FakeHermesProcess: HermesProcessProtocol {

    var onStdoutData: ((Data) -> Void)?
    var onStderrData: ((Data) -> Void)?
    var onExit: ((Int32) -> Void)?

    private let stdoutScript: [Data]
    private let exitCode: Int32
    private let hangForever: Bool

    private let lock = NSLock()
    private var running = false
    private var terminateCount = 0

    init(script: [Data] = [], exitCode: Int32 = 0, hangForever: Bool = false) {
        self.stdoutScript = script
        self.exitCode = exitCode
        self.hangForever = hangForever
    }

    var isRunning: Bool {
        lock.lock(); defer { lock.unlock() }
        return running
    }

    var didTerminate: Bool {
        lock.lock(); defer { lock.unlock() }
        return terminateCount > 0
    }

    func start() throws {
        lock.lock(); running = true; lock.unlock()
        for chunk in stdoutScript {
            onStdoutData?(chunk)
        }
        if !hangForever {
            lock.lock(); running = false; lock.unlock()
            onExit?(exitCode)
        }
    }

    func terminate() {
        lock.lock()
        terminateCount += 1
        running = false
        lock.unlock()
        onExit?(exitCode)
    }
}

// MARK: - Fixtures (exact event shapes, bridge live-verified 2026-12-10 on v0.23.6)

private let hermesFixtureFull = """
{"type":"system","subtype":"init"}
{"type":"text","text":"Hello"}
{"type":"text","text":", world!"}
{"type":"result","session_id":"local-abc123","exit_code":0,"tokens":{"input":12,"output":7},"duration_ms":1321}
"""

private let hermesFixtureResultError = """
{"type":"system","subtype":"init"}
{"type":"text","text":"doomed"}
{"type":"result","session_id":"local-err","exit_code":1,"tokens":{"input":3,"output":2},"duration_ms":50}
"""

private let hermesResultOKLine =
    "{\"type\":\"result\",\"session_id\":\"local-abc123\",\"exit_code\":0,\"tokens\":{\"input\":1,\"output\":1},\"duration_ms\":10}"

/// Stand-in executable for resolveBinary(): always present on macOS, never
/// actually executed by these tests (the processFactory seam intercepts).
private let fakeBinaryPath = "/usr/bin/true"

private func hermesConfig() -> ProviderConfig {
    var config = ProviderConfig()
    config.extras = ["binary": fakeBinaryPath]
    return config
}

// MARK: - Entry point

public func runHermesCLIProviderTests() -> [String] {
    var failures: [String] = []
    testParserThinkingOnce(failures: &failures)
    testParserTextChunks(failures: &failures)
    testParserResultDone(failures: &failures)
    testParserResultNonZeroExit(failures: &failures)
    testParserToleratesNoise(failures: &failures)
    testParserFinishFallbacks(failures: &failures)
    testBuildArgumentsBase(failures: &failures)
    testBuildArgumentsResumeAndSafeMode(failures: &failures)
    testResolveBinaryOverride(failures: &failures)
    testProbeMissingBinaryIsFalse(failures: &failures)
    testProbeTrueFalseBinaries(failures: &failures)
    testSendReplaysFixture(failures: &failures)
    testSendHandlesSplitChunks(failures: &failures)
    testSendPassesResumeAndSafeMode(failures: &failures)
    testSendNonZeroExitWithoutResult(failures: &failures)
    testSendResultNonZeroExit(failures: &failures)
    testSendLaunchFailure(failures: &failures)
    testSendTimeoutWatchdog(failures: &failures)
    testCancelTerminatesProcess(failures: &failures)
    return failures
}

// MARK: - NDJSON parser tests (pure — no process, no clock)

private func testParserThinkingOnce(failures: inout [String]) {
    let parser = HermesNDJSONParser()
    checkEqual(parser.consume(line: "{\"type\":\"system\",\"subtype\":\"init\"}"),
               [.thinking], "system/init emits thinking", failures: &failures)
    checkEqual(parser.consume(line: "{\"type\":\"system\",\"subtype\":\"init\"}"),
               [], "second system/init emits nothing", failures: &failures)
    checkEqual(parser.consume(line: "{\"type\":\"system\",\"subtype\":\"other\"}"),
               [], "non-init system events ignored", failures: &failures)
}

private func testParserTextChunks(failures: inout [String]) {
    let parser = HermesNDJSONParser()
    checkEqual(parser.consume(line: "{\"type\":\"text\",\"text\":\"Hello\"}"),
               [.chunk("Hello")], "text event becomes chunk", failures: &failures)
    checkEqual(parser.consume(line: "{\"type\":\"text\",\"text\":\"\"}"),
               [], "empty text ignored", failures: &failures)
}

private func testParserResultDone(failures: inout [String]) {
    let parser = HermesNDJSONParser()
    let events = parser.consume(line: hermesResultOKLine)
    checkEqual(events,
               [.done(sessionId: "local-abc123",
                      meta: ["duration_ms": "10", "exit_code": "0"])],
               "result event becomes done with session id + meta",
               failures: &failures)
    checkEqual(parser.capturedSessionId, "local-abc123", "session id captured", failures: &failures)
    check(parser.sawResult, "sawResult flag set", failures: &failures)
}

private func testParserResultNonZeroExit(failures: inout [String]) {
    let parser = HermesNDJSONParser()
    let events = parser.consume(line:
        "{\"type\":\"result\",\"session_id\":\"local-x\",\"exit_code\":1,\"duration_ms\":50}")
    checkEqual(events.count, 1, "non-zero result yields one event", failures: &failures)
    if let first = events.first, case let .error(message) = first {
        check(message.contains("exit code 1"), "error mentions exit code", failures: &failures)
    } else {
        failures.append("non-zero result: expected .error, got \(String(describing: events.first))")
    }
}

private func testParserToleratesNoise(failures: inout [String]) {
    let parser = HermesNDJSONParser()
    checkEqual(parser.consume(line: "not json at all"), [], "garbage line ignored", failures: &failures)
    checkEqual(parser.consume(line: "   "), [], "blank line ignored", failures: &failures)
    checkEqual(parser.consume(line: ""), [], "empty line ignored", failures: &failures)
    checkEqual(parser.consume(line: "{\"type\":\"some_future_type\",\"x\":1}"),
               [], "unknown event types ignored (forward compatible)", failures: &failures)
}

private func testParserFinishFallbacks(failures: inout [String]) {
    let cleanExit = HermesNDJSONParser()
    checkEqual(cleanExit.finish(processExitCode: 0, stderrTail: ""),
               [.error("hermes ended without a result event")],
               "exit 0 without result is an error", failures: &failures)

    let badExit = HermesNDJSONParser()
    checkEqual(badExit.finish(processExitCode: 2, stderrTail: "boom"),
               [.error("hermes exited with code 2 — boom")],
               "non-zero exit reports code + stderr tail", failures: &failures)

    let withResult = HermesNDJSONParser()
    _ = withResult.consume(line: hermesResultOKLine)
    checkEqual(withResult.finish(processExitCode: 0, stderrTail: ""),
               [], "after result, finish() is silent", failures: &failures)
}

// MARK: - Argument construction (pure)

private func testBuildArgumentsBase(failures: inout [String]) {
    checkEqual(HermesCLI.buildArguments(message: "hi", sessionId: nil, safeMode: false),
               ["chat", "-q", "hi", "--oneshot", "--format", "stream-json"],
               "base argv matches bridge contract", failures: &failures)
    checkEqual(HermesCLI.buildArguments(message: "hi", sessionId: "", safeMode: false),
               ["chat", "-q", "hi", "--oneshot", "--format", "stream-json"],
               "empty session id adds no --resume", failures: &failures)
}

private func testBuildArgumentsResumeAndSafeMode(failures: inout [String]) {
    checkEqual(HermesCLI.buildArguments(message: "hi", sessionId: "local-x", safeMode: false),
               ["chat", "-q", "hi", "--oneshot", "--format", "stream-json",
                "--resume", "local-x"],
               "--resume appended with session id", failures: &failures)
    checkEqual(HermesCLI.buildArguments(message: "hi", sessionId: nil, safeMode: true),
               ["chat", "-q", "hi", "--oneshot", "--format", "stream-json",
                "--safe-mode"],
               "--safe-mode appended when enabled", failures: &failures)
    checkEqual(HermesCLI.buildArguments(message: "hi", sessionId: "local-x", safeMode: true),
               ["chat", "-q", "hi", "--oneshot", "--format", "stream-json",
                "--resume", "local-x", "--safe-mode"],
               "--resume before --safe-mode", failures: &failures)
}

// MARK: - Binary resolution + probe (hermetic: no hermes, no network)

private func testResolveBinaryOverride(failures: inout [String]) {
    var config = ProviderConfig()
    config.extras = ["binary": "/nonexistent/hermes-for-unit-tests"]
    checkEqual(HermesCLI.resolveBinary(config: config), nil,
               "missing override resolves to nil", failures: &failures)

    config.extras = ["binary": fakeBinaryPath]
    checkEqual(HermesCLI.resolveBinary(config: config), fakeBinaryPath,
               "existing override wins", failures: &failures)
}

private func testProbeMissingBinaryIsFalse(failures: inout [String]) {
    let provider = HermesCLI()
    var config = ProviderConfig()
    config.extras = ["binary": "/nonexistent/hermes-for-unit-tests"]
    provider.updateConfig(config)
    let result = runAsync(timeout: 10) { await provider.probe() }
    checkEqual(result, false, "missing binary probes false (never spawns)", failures: &failures)
}

private func testProbeTrueFalseBinaries(failures: inout [String]) {
    let ok = HermesCLI()
    var okConfig = ProviderConfig()
    okConfig.extras = ["binary": "/usr/bin/true"]
    ok.updateConfig(okConfig)
    checkEqual(runAsync(timeout: 10) { await ok.probe() }, true,
               "`true --version` exits 0 → available", failures: &failures)

    let bad = HermesCLI()
    var badConfig = ProviderConfig()
    badConfig.extras = ["binary": "/usr/bin/false"]
    bad.updateConfig(badConfig)
    checkEqual(runAsync(timeout: 10) { await bad.probe() }, false,
               "`false --version` exits non-zero → unavailable", failures: &failures)
}

// MARK: - send() through the processFactory seam (fixtures only)

private func testSendReplaysFixture(failures: inout [String]) {
    let fixtureData = hermesFixtureFull.data(using: .utf8)!
    let fake = FakeHermesProcess(script: [fixtureData])
    let provider = HermesCLI()
    provider.processFactory = { _, _ in fake }

    let events = collectEvents(provider.send(ChatRequest(message: "hi", config: hermesConfig())))
    let expected: [ChatEvent]? = [
        .thinking,
        .chunk("Hello"),
        .chunk(", world!"),
        .done(sessionId: "local-abc123",
              meta: ["duration_ms": "1321", "exit_code": "0"]),
    ]
    checkEqual(events, expected, "NDJSON fixture replays as event stream", failures: &failures)
}

private func testSendHandlesSplitChunks(failures: inout [String]) {
    // Same fixture delivered in two byte chunks, split mid-line: the line
    // buffer must reassemble it (ASCII fixture, so byte splits are safe).
    let full = hermesFixtureFull.data(using: .utf8)!
    let split = full.count / 2
    let fake = FakeHermesProcess(script: [full.subdata(in: 0..<split),
                                          full.subdata(in: split..<full.count)])
    let provider = HermesCLI()
    provider.processFactory = { _, _ in fake }

    let events = collectEvents(provider.send(ChatRequest(message: "hi", config: hermesConfig())))
    let expected: [ChatEvent]? = [
        .thinking,
        .chunk("Hello"),
        .chunk(", world!"),
        .done(sessionId: "local-abc123",
              meta: ["duration_ms": "1321", "exit_code": "0"]),
    ]
    checkEqual(events, expected, "split chunks reassemble into same events", failures: &failures)
}

private func testSendPassesResumeAndSafeMode(failures: inout [String]) {
    let okData = hermesResultOKLine.data(using: .utf8)!
    var capturedBinary = ""
    var capturedArgs: [String] = []
    let provider = HermesCLI()

    // Turn 1: continuation → --resume, safe-mode toggle on.
    let fake1 = FakeHermesProcess(script: [okData])
    provider.processFactory = { binary, args in
        capturedBinary = binary
        capturedArgs = args
        return fake1
    }
    var safeConfig = hermesConfig()
    safeConfig.safeMode = true
    _ = collectEvents(provider.send(ChatRequest(message: "recall this",
                                               sessionId: "local-abc123",
                                               config: safeConfig)))
    checkEqual(capturedBinary, fakeBinaryPath, "binary override reaches the factory", failures: &failures)
    checkEqual(capturedArgs,
               ["chat", "-q", "recall this", "--oneshot", "--format", "stream-json",
                "--resume", "local-abc123", "--safe-mode"],
               "argv carries --resume and --safe-mode", failures: &failures)

    // Turn 2: fresh conversation, no safe mode.
    let fake2 = FakeHermesProcess(script: [okData])
    provider.processFactory = { _, args in
        capturedArgs = args
        return fake2
    }
    _ = collectEvents(provider.send(ChatRequest(message: "fresh", config: hermesConfig())))
    checkEqual(capturedArgs,
               ["chat", "-q", "fresh", "--oneshot", "--format", "stream-json"],
               "argv without resume/safe-mode for new conversations", failures: &failures)
}

private func testSendNonZeroExitWithoutResult(failures: inout [String]) {
    let fake = FakeHermesProcess(script: [], exitCode: 1)
    let provider = HermesCLI()
    provider.processFactory = { _, _ in fake }

    let events = collectEvents(provider.send(ChatRequest(message: "hi", config: hermesConfig())))
    checkEqual(events, [.error("hermes exited with code 1")],
               "non-zero exit without result is a terminal error", failures: &failures)
}

private func testSendResultNonZeroExit(failures: inout [String]) {
    let fixtureData = hermesFixtureResultError.data(using: .utf8)!
    let fake = FakeHermesProcess(script: [fixtureData])
    let provider = HermesCLI()
    provider.processFactory = { _, _ in fake }

    let events = collectEvents(provider.send(ChatRequest(message: "hi", config: hermesConfig())))
    checkEqual(events,
               [.thinking, .chunk("doomed"), .error("hermes reported exit code 1")],
               "result line with non-zero exit code errors after output",
               failures: &failures)
}

private func testSendLaunchFailure(failures: inout [String]) {
    let provider = HermesCLI()
    provider.processFactory = { _, _ in
        throw NSError(domain: "shiibby.tests", code: 42, userInfo: nil)
    }
    let events = collectEvents(provider.send(ChatRequest(message: "hi", config: hermesConfig())))
    checkEqual(events?.count, 1, "launch failure yields exactly one event", failures: &failures)
    if let first = events?.first, case let .error(message) = first {
        check(message.contains("failed to launch"), "error mentions launch failure", failures: &failures)
    } else {
        failures.append("launch failure: expected .error, got \(String(describing: events?.first))")
    }
}

private func testSendTimeoutWatchdog(failures: inout [String]) {
    let fake = FakeHermesProcess(hangForever: true)
    let provider = HermesCLI()
    provider.processFactory = { _, _ in fake }

    var config = hermesConfig()
    config.extras["timeoutSeconds"] = "0.3"
    let events = collectEvents(provider.send(ChatRequest(message: "slow", config: config)),
                               timeout: 10)
    check(events != nil, "watchdog must finish the stream", failures: &failures)
    if let events = events {
        checkEqual(events.count, 1, "exactly one timeout event", failures: &failures)
        if let first = events.first, case let .error(message) = first {
            check(message.contains("timed out"), "error mentions timeout", failures: &failures)
        } else {
            failures.append("timeout: expected .error, got \(String(describing: events.first))")
        }
    }
    check(fake.didTerminate, "watchdog terminates the wedged process", failures: &failures)
}

private func testCancelTerminatesProcess(failures: inout [String]) {
    let fake = FakeHermesProcess(hangForever: true)
    let provider = HermesCLI()
    provider.processFactory = { _, _ in fake }
    let stream = provider.send(ChatRequest(message: "hi", config: hermesConfig()))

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
    provider.cancel()
    _ = semaphore.wait(timeout: .now() + 5)

    let events = box.value
    check(events != nil, "cancel finishes the stream", failures: &failures)
    if let events = events {
        checkEqual(events, [], "cancel emits no events (quiet teardown)", failures: &failures)
    }
    check(fake.didTerminate, "cancel terminates the process", failures: &failures)
}