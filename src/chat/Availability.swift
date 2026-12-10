import Foundation

// Per-provider availability probing (REQ-CHAT-02).
//
// Cheap probes only — no model calls:
//   OpenAI-compatible → GET {endpoint}/models (provider-side 2 s timeout)
//   Hermes CLI        → `hermes --version` exit 0
//
// This orchestrator adds a hard per-provider timeout on top, caches the latest
// status, and exposes the snapshot the 💬 badge / settings UI labels read.
//
// Cadence is the CALLER's job — no timers are installed here in v0. The app
// delegate should call refreshAll() on launch, on wake, and on a ~5-minute
// timer while chat is enabled, then push the result into the registry:
//
//     registry.updateAvailability(await availability.refreshAll())
//
// Unit tests use fake providers (instant yes/no) — never the network.

final class Availability {

    /// Hard ceiling per probe() call, independent of each provider's own
    /// internal timeout.
    static let defaultProbeTimeout: TimeInterval = 5.0
    /// Suggested re-probe cadence for the app-delegate timer (5 min).
    static let suggestedRepProbeInterval: TimeInterval = 300

    private struct Entry {
        let id: String
        let provider: any ChatProvider
    }

    private let lock = NSLock()
    private var entries: [Entry] = []
    private var cache: [String: Bool] = [:]
    private var lastProbedAt: [String: Date] = [:]
    let probeTimeout: TimeInterval

    init(providers: [any ChatProvider] = [],
         probeTimeout: TimeInterval = Availability.defaultProbeTimeout) {
        self.probeTimeout = probeTimeout
        for provider in providers {
            register(provider)
        }
    }

    /// Convenience: build from an already-populated registry.
    convenience init(registry: ProviderRegistry,
                     probeTimeout: TimeInterval = Availability.defaultProbeTimeout) {
        let providers = registry.registeredIds.compactMap { registry.provider(withId: $0) }
        self.init(providers: providers, probeTimeout: probeTimeout)
    }

    func register(_ provider: any ChatProvider) {
        lock.lock()
        entries.removeAll { $0.id == provider.id }
        entries.append(Entry(id: provider.id, provider: provider))
        lock.unlock()
    }

    // MARK: probing

    /// Probe one provider under the hard timeout; cache + return the result.
    @discardableResult
    func probe(_ provider: any ChatProvider) async -> Bool {
        let available = await probeWithTimeout(provider, timeout: probeTimeout)
        cacheResult(provider.id, available)
        return available
    }

    /// Synchronous cache write — keeps NSLock out of async contexts.
    private func cacheResult(_ id: String, _ available: Bool) {
        lock.lock()
        cache[id] = available
        lastProbedAt[id] = Date()
        lock.unlock()
    }

    /// Probe every registered provider (sequentially — probes are cheap and
    /// this keeps cadence load predictable). Returns the fresh snapshot.
    @discardableResult
    func refreshAll() async -> [String: Bool] {
        let snapshotEntries = currentEntries()

        var result: [String: Bool] = [:]
        for entry in snapshotEntries {
            result[entry.id] = await probe(entry.provider)
        }
        return result
    }

    private func currentEntries() -> [Entry] {
        lock.lock()
        defer { lock.unlock() }
        return entries
    }

    /// Race a provider's probe() against the hard timeout; first result wins,
    /// a timeout counts as unavailable. The winner returns immediately even
    /// if the loser hangs (the loser is cancelled and left to finish on its
    /// own — a leaked probe task is better than a blocked refresh cycle).
    private func probeWithTimeout(_ provider: any ChatProvider, timeout: TimeInterval) async -> Bool {
        await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            let state = NSLock()
            var resumed = false
            func resume(_ value: Bool) {
                state.lock()
                if resumed {
                    state.unlock()
                    return
                }
                resumed = true
                state.unlock()
                continuation.resume(returning: value)
            }

            let probeTask = Task {
                let value = await provider.probe()
                resume(value)
            }
            let timeoutTask = Task {
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                if Task.isCancelled { return }
                probeTask.cancel()
                resume(false)
            }
            // If the probe won, stop the timer; if the timer won, the probe
            // task was already cancelled above.
            Task {
                _ = await probeTask.value
                timeoutTask.cancel()
            }
        }
    }

    // MARK: cached status (UI labels)

    /// Last known status for one provider; nil = never probed.
    func status(for providerId: String) -> Bool? {
        lock.lock()
        defer { lock.unlock() }
        return cache[providerId]
    }

    func lastProbed(for providerId: String) -> Date? {
        lock.lock()
        defer { lock.unlock() }
        return lastProbedAt[providerId]
    }

    /// Full snapshot for the settings ▸ Chat status rows / 💬 badge gating.
    var snapshot: [String: Bool] {
        lock.lock()
        defer { lock.unlock() }
        return cache
    }
}