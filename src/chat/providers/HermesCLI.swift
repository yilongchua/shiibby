import Foundation

// PROVIDER 2 — Hermes CLI bridge (REQ-CHAT-04).
//
// Per message, spawns:
//   hermes chat -q "<message>" --oneshot --format stream-json
//   [+ --resume <session_id> when continuing a conversation]
//   [+ --safe-mode when the per-conversation toggle is on]
//
// stdout is NDJSON (bridge live-verified 2026-12-10 on Hermes v0.23.6):
//   {"type":"system","subtype":"init"}                  → thinking pose
//   {"type":"text","text":"…"}                          → streamed chunks
//   {"type":"result","session_id":"local-…",            → capture session id
//    "exit_code":0,"tokens":{…},"duration_ms":N}         for --resume next turn
//
// The bridge is a FULL AGENT (tools, memory, skills) — not just a model —
// hence the optional --safe-mode. shiibby never bundles or requires Hermes:
// absent CLI → probe false → provider silently skipped (REQ-CHAT-02/05).
//
// Testability: process spawning goes through the injectable
// `HermesProcessProtocol` seam (`processFactory`), so unit tests replay NDJSON
// fixtures and never spawn the real CLI (no model calls, no session pollution).

// MARK: - Process seam

/// Minimal process surface HermesCLI needs. Injectable for tests.
protocol HermesProcessProtocol: AnyObject {
    var onStdoutData: ((Data) -> Void)? { get set }
    var onStderrData: ((Data) -> Void)? { get set }
    var onExit: ((Int32) -> Void)? { get set }
    var isRunning: Bool { get }
    func start() throws
    func terminate()
}

/// Production implementation: Foundation `Process` with piped stdout/stderr.
final class SystemHermesProcess: HermesProcessProtocol {

    private let process = Process()
    private let stdoutPipe = Pipe()
    private let stderrPipe = Pipe()

    var onStdoutData: ((Data) -> Void)?
    var onStderrData: ((Data) -> Void)?
    var onExit: ((Int32) -> Void)?

    init(executablePath: String, arguments: [String]) throws {
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
    }

    func start() throws {
        stdoutPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if !data.isEmpty {
                self?.onStdoutData?(data)
            }
        }
        stderrPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if !data.isEmpty {
                self?.onStderrData?(data)
            }
        }
        process.terminationHandler = { [weak self] proc in
            guard let self = self else { return }
            // Detach handlers, then drain anything still buffered so trailing
            // output is not lost. After process exit the write ends are closed,
            // so availableData returns promptly (buffered bytes or empty).
            self.stdoutPipe.fileHandleForReading.readabilityHandler = nil
            self.stderrPipe.fileHandleForReading.readabilityHandler = nil
            let trailingOut = self.stdoutPipe.fileHandleForReading.availableData
            if !trailingOut.isEmpty {
                self.onStdoutData?(trailingOut)
            }
            let trailingErr = self.stderrPipe.fileHandleForReading.availableData
            if !trailingErr.isEmpty {
                self.onStderrData?(trailingErr)
            }
            self.onExit?(proc.terminationStatus)
        }
        try process.run()
    }

    var isRunning: Bool { process.isRunning }

    func terminate() {
        if process.isRunning {
            process.terminate()
        }
    }
}

// MARK: - NDJSON parser

/// Pure parser for `hermes chat --format stream-json` stdout lines.
/// Unit-testable with fixture strings — no process, no network, no clock.
final class HermesNDJSONParser {

    private(set) var thinkingEmitted = false
    private(set) var capturedSessionId: String?
    private(set) var sawResult = false

    /// Consume one stdout line; returns zero or more ChatEvents.
    /// Non-JSON noise is tolerated (ignored) — the CLI may print banners.
    func consume(line: String) -> [ChatEvent] {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return [] }
        guard let data = trimmed.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return []
        }
        let type = obj["type"] as? String ?? ""
        switch type {
        case "system":
            // system/init → thinking pose, emitted once at start.
            if (obj["subtype"] as? String) == "init" && !thinkingEmitted {
                thinkingEmitted = true
                return [.thinking]
            }
            return []

        case "text":
            if let text = obj["text"] as? String, !text.isEmpty {
                return [.chunk(text)]
            }
            return []

        case "result":
            sawResult = true
            if let sid = obj["session_id"] as? String, !sid.isEmpty {
                capturedSessionId = sid
            }
            var meta: [String: String] = [:]
            if let duration = obj["duration_ms"] {
                meta["duration_ms"] = HermesNDJSONParser.stringify(duration)
            }
            if let code = obj["exit_code"] as? Int {
                meta["exit_code"] = String(code)
            }
            let exitCode = obj["exit_code"] as? Int ?? 0
            if exitCode != 0 {
                return [.error("hermes reported exit code \(exitCode)")]
            }
            return [.done(sessionId: capturedSessionId, meta: meta)]

        default:
            return []   // unknown event types are ignored (forward compatible)
        }
    }

    /// Called once after the process exited. Emits the terminal event when the
    /// stream never produced a `result` line.
    func finish(processExitCode: Int32, stderrTail: String) -> [ChatEvent] {
        if sawResult { return [] }
        if processExitCode != 0 {
            let suffix = stderrTail.isEmpty ? "" : " — \(stderrTail)"
            return [.error("hermes exited with code \(processExitCode)\(suffix)")]
        }
        return [.error("hermes ended without a result event")]
    }

    private static func stringify(_ value: Any) -> String {
        if let i = value as? Int { return String(i) }
        if let d = value as? Double {
            return d.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(d)) : String(d)
        }
        return String(describing: value)
    }
}

// MARK: - Provider

final class HermesCLI: ChatProvider, ConfigurableProvider {

    let id = ChatProviderID.hermesCLI
    let displayName = "Hermes CLI"
    let kind: ProviderKind = .local

    /// Default per-turn timeout; override via config.extras["timeoutSeconds"].
    static let defaultTimeout: TimeInterval = 120
    /// Internal ceiling for the `--version` probe (no model call).
    static let probeTimeout: TimeInterval = 5

    /// Test seam: when non-nil, send() launches through this factory instead
    /// of spawning the real CLI. Production code never sets it.
    var processFactory: ((String, [String]) throws -> HermesProcessProtocol)?

    private let lock = NSLock()
    private var config = ProviderConfig()
    private var activeContext: SendContext?

    // MARK: ConfigurableProvider (feeds probe(); send carries its own config)

    func updateConfig(_ config: ProviderConfig) {
        lock.lock()
        self.config = config
        lock.unlock()
    }

    /// Synchronous config snapshot — keeps NSLock out of async contexts.
    private func snapshotConfig() -> ProviderConfig {
        lock.lock()
        defer { lock.unlock() }
        return config
    }

    // MARK: ChatProvider

    /// `hermes --version` exits 0 → available. Cheap; no model call (REQ-CHAT-02).
    func probe() async -> Bool {
        let cfg = snapshotConfig()
        guard let binary = HermesCLI.resolveBinary(config: cfg) else { return false }
        return await HermesCLI.runVersionProbe(binary: binary)
    }

    /// Stream one turn through the CLI bridge.
    func send(_ request: ChatRequest) -> AsyncStream<ChatEvent> {
        let (stream, continuation) = AsyncStream<ChatEvent>.makeStream()

        let timeout: TimeInterval
        if let raw = request.config.extras["timeoutSeconds"],
           let parsed = Double(raw), parsed > 0 {
            timeout = parsed
        } else {
            timeout = HermesCLI.defaultTimeout
        }

        guard let binary = HermesCLI.resolveBinary(config: request.config) else {
            continuation.yield(.error("hermes CLI not found — install Hermes or set extras[\"binary\"]"))
            continuation.finish()
            return stream
        }

        let arguments = HermesCLI.buildArguments(
            message: request.message,
            sessionId: request.sessionId,
            safeMode: request.config.safeMode)

        let context = SendContext(continuation: continuation)
        lock.lock()
        let previous = activeContext
        activeContext = context
        lock.unlock()
        previous?.finishSilently()   // a new turn supersedes any in-flight one

        continuation.onTermination = { [weak self] _ in
            self?.cancel()
        }

        do {
            let process: HermesProcessProtocol
            if let factory = processFactory {
                process = try factory(binary, arguments)
            } else {
                process = try SystemHermesProcess(executablePath: binary, arguments: arguments)
            }
            context.attach(process: process)
            process.onStdoutData = { [weak context] data in context?.feed(data) }
            process.onStderrData = { [weak context] data in context?.appendStderr(data) }
            process.onExit = { [weak context] code in context?.handleExit(code: code) }
            try process.start()

            let watchdog = Task { [weak context] in
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                if Task.isCancelled { return }
                context?.fireTimeout(seconds: timeout)
            }
            context.setWatchdog(watchdog)
        } catch {
            context.handleLaunchFailure(error)
        }

        return stream
    }

    /// Terminate the in-flight CLI process (Esc / click-away / registry fallback).
    func cancel() {
        lock.lock()
        let context = activeContext
        activeContext = nil
        lock.unlock()
        context?.finishSilently()
    }

    // MARK: argument construction (pure — unit-tested)

    /// Exact bridge contract, live-verified 2026-12-10 on v0.23.6:
    /// `chat -q <msg> --oneshot --format stream-json [--resume <sid>] [--safe-mode]`
    static func buildArguments(message: String, sessionId: String?, safeMode: Bool) -> [String] {
        var args = ["chat", "-q", message, "--oneshot", "--format", "stream-json"]
        if let sessionId = sessionId, !sessionId.isEmpty {
            args += ["--resume", sessionId]
        }
        if safeMode {
            args += ["--safe-mode"]
        }
        return args
    }

    // MARK: binary resolution (pure — unit-tested)

    /// extras["binary"] override → PATH scan → known install location.
    static func resolveBinary(config: ProviderConfig) -> String? {
        if let override = config.extras["binary"], !override.isEmpty {
            return FileManager.default.isExecutableFile(atPath: override) ? override : nil
        }
        if let pathEnv = ProcessInfo.processInfo.environment["PATH"] {
            for dir in pathEnv.split(separator: ":") where !dir.isEmpty {
                let candidate = String(dir) + "/hermes"
                if FileManager.default.isExecutableFile(atPath: candidate) {
                    return candidate
                }
            }
        }
        let home = NSHomeDirectory()
        let known = home + "/.hermes/hermes-agent/.hermes/bin/hermes"
        if FileManager.default.isExecutableFile(atPath: known) {
            return known
        }
        return nil
    }

    // MARK: probe runner (real Process; used only by probe(), never in tests
    // except with /usr/bin/true-style binaries or a nonexistent path)

    static func runVersionProbe(binary: String) async -> Bool {
        await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            let guardOnce = ResumeGuard(continuation)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: binary)
            process.arguments = ["--version"]
            process.standardOutput = Pipe()
            process.standardError = Pipe()

            process.terminationHandler = { proc in
                guardOnce.resume(proc.terminationStatus == 0)
            }
            do {
                try process.run()
            } catch {
                guardOnce.resume(false)
                return
            }
            // Hard ceiling so a wedged CLI can't hang the probe forever.
            DispatchQueue.global().asyncAfter(deadline: .now() + probeTimeout) {
                if process.isRunning {
                    process.terminate()
                }
                // terminate() drives terminationHandler → resume(false);
                // belt-and-braces resume in case the handler is ever missed.
                guardOnce.resume(false)
            }
        }
    }
}

/// Resume-once guard for `runVersionProbe`: thread-safe resume of a
/// CheckedContinuation from arbitrary threads (termination handler + timeout
/// race). `@unchecked Sendable` because the NSLock serializes all access.
private final class ResumeGuard: @unchecked Sendable {
    private let lock = NSLock()
    private var resumed = false
    private let continuation: CheckedContinuation<Bool, Never>

    init(_ continuation: CheckedContinuation<Bool, Never>) {
        self.continuation = continuation
    }

    func resume(_ value: Bool) {
        lock.lock()
        if resumed {
            lock.unlock()
            return
        }
        resumed = true
        lock.unlock()
        continuation.resume(returning: value)
    }
}

// MARK: - Per-send state

/// Owns one send()'s line buffering + terminal-event discipline. Callbacks
/// arrive from process/queue threads; everything here is lock-guarded and the
/// stream is finished exactly once.
final class SendContext {

    private let lock = NSLock()
    private let continuation: AsyncStream<ChatEvent>.Continuation
    private let parser = HermesNDJSONParser()
    private var lineBuffer = Data()
    private var stderrTail = Data()
    private var finished = false
    private var process: HermesProcessProtocol?
    private var watchdog: Task<Void, Never>?

    init(continuation: AsyncStream<ChatEvent>.Continuation) {
        self.continuation = continuation
    }

    func attach(process: HermesProcessProtocol) {
        lock.lock()
        self.process = process
        lock.unlock()
    }

    func setWatchdog(_ task: Task<Void, Never>) {
        lock.lock()
        watchdog = task
        lock.unlock()
    }

    func appendStderr(_ data: Data) {
        lock.lock()
        stderrTail.append(data)
        if stderrTail.count > 2000 {
            stderrTail.removeFirst(stderrTail.count - 2000)
        }
        lock.unlock()
    }

    /// Feed stdout bytes: split into complete lines, parse, yield events.
    func feed(_ data: Data) {
        lock.lock()
        if finished {
            lock.unlock()
            return
        }
        lineBuffer.append(data)
        var lines: [String] = []
        while let idx = lineBuffer.firstIndex(of: 0x0A) {   // \n
            let lineData = lineBuffer.subdata(in: lineBuffer.startIndex..<idx)
            lineBuffer.removeSubrange(lineBuffer.startIndex...idx)
            if let line = String(data: lineData, encoding: .utf8) {
                lines.append(line)
            }
        }
        var events: [ChatEvent] = []
        for line in lines {
            events += parser.consume(line: line)
        }
        lock.unlock()
        for event in events {
            continuation.yield(event)
        }
    }

    /// Process exited: flush a trailing partial line, emit the terminal event
    /// if no `result` line ever arrived, then finish the stream.
    func handleExit(code: Int32) {
        lock.lock()
        if finished {
            lock.unlock()
            return
        }
        finished = true
        let watchdog = self.watchdog
        self.watchdog = nil
        lock.unlock()
        watchdog?.cancel()

        var pending: [ChatEvent] = []
        lock.lock()
        if !lineBuffer.isEmpty {
            if let line = String(data: lineBuffer, encoding: .utf8) {
                pending += parser.consume(line: line)
            }
            lineBuffer.removeAll()
        }
        let stderrText = String(data: stderrTail, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        pending += parser.finish(processExitCode: code, stderrTail: stderrText)
        lock.unlock()

        for event in pending {
            continuation.yield(event)
        }
        continuation.finish()
    }

    /// Watchdog fired: terminate the process, emit .error, finish.
    func fireTimeout(seconds: TimeInterval) {
        lock.lock()
        if finished {
            lock.unlock()
            return
        }
        finished = true
        let watchdog = self.watchdog
        let process = self.process
        self.watchdog = nil
        lock.unlock()
        watchdog?.cancel()
        process?.terminate()
        continuation.yield(.error("hermes timed out after \(Int(seconds))s"))
        continuation.finish()
    }

    func handleLaunchFailure(_ error: Error) {
        lock.lock()
        if finished {
            lock.unlock()
            return
        }
        finished = true
        lock.unlock()
        continuation.yield(.error("failed to launch hermes: \(error.localizedDescription)"))
        continuation.finish()
    }

    /// Quiet teardown (cancel / superseded turn): terminate + finish, no event.
    func finishSilently() {
        lock.lock()
        if finished {
            lock.unlock()
            return
        }
        finished = true
        let watchdog = self.watchdog
        let process = self.process
        self.watchdog = nil
        lock.unlock()
        watchdog?.cancel()
        process?.terminate()
        continuation.finish()
    }
}