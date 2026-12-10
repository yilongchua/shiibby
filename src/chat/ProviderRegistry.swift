import Foundation

// Provider registry (REQ-CHAT-05/06): registration, active-provider
// selection, fallback order, per-provider namespaced session ids, and the
// availability snapshot the UI labels read.
//
// Ground rule 6 (plan.md): registries over switches. UI-facing code never
// branches on provider identity — everything flows through `send(_:)`,
// which returns ONE AsyncStream<ChatEvent> no matter how many providers
// were tried behind it. The registry never touches AppKit; when every
// provider is down it emits .error and the UI decides what to show.

// MARK: - Config injection seam

/// Providers that read their own config (endpoint URL, CLI binary path)
/// for probing accept updates through this protocol. The registry pushes
/// settings changes here — a protocol cast, not a provider-name switch.
protocol ConfigurableProvider: AnyObject {
    func updateConfig(_ config: ProviderConfig)
}

// MARK: - Registry

final class ProviderRegistry {

    // MARK: types

    private struct Entry {
        let id: String
        let provider: any ChatProvider
    }

    // MARK: state (all guarded by `lock`)

    private let lock = NSLock()
    private var entries: [Entry] = []            // registration order
    private var byId: [String: any ChatProvider] = [:]
    private var settings: ChatSettings
    /// providerId → last session id. In-memory only, namespaced per
    /// provider (REQ-CHAT-03) so `--resume` history never mixes.
    private var sessionIds: [String: String] = [:]
    /// providerId → last probe outcome. Absent key = never probed (unknown).
    private var availability: [String: Bool] = [:]
    private var inflightSend: Task<Void, Never>?
    private var currentProviderId: String?

    // MARK: init

    init(settings: ChatSettings = ChatSettings()) {
        self.settings = settings
    }

    // MARK: registration

    /// Register (or replace) a provider. Pushes the current per-provider
    /// config so probing uses fresh settings immediately.
    func register(_ provider: any ChatProvider) {
        lock.lock()
        byId[provider.id] = provider
        entries.removeAll { $0.id == provider.id }
        entries.append(Entry(id: provider.id, provider: provider))
        let config = settings.configs[provider.id] ?? ProviderConfig()
        lock.unlock()
        if let configurable = provider as? ConfigurableProvider {
            configurable.updateConfig(config)
        }
    }

    func provider(withId id: String) -> (any ChatProvider)? {
        lock.lock(); defer { lock.unlock() }
        return byId[id]
    }

    /// Registered provider ids, in registration order.
    var registeredIds: [String] {
        lock.lock(); defer { lock.unlock() }
        return entries.map { $0.id }
    }

    // MARK: settings

    /// Settings changed (Settings ▸ Chat): swap them and push per-provider
    /// configs. Provider switching is a settings change — no restart.
    func updateSettings(_ newSettings: ChatSettings) {
        lock.lock()
        settings = newSettings
        let configs = newSettings.configs
        let registered = entries
        lock.unlock()
        for entry in registered {
            if let configurable = entry.provider as? ConfigurableProvider {
                configurable.updateConfig(configs[entry.id] ?? ProviderConfig())
            }
        }
    }

    var currentSettings: ChatSettings {
        lock.lock(); defer { lock.unlock() }
        return settings
    }

    // MARK: availability snapshot (UI labels + fallback skipping)

    /// Push a probe snapshot (from `Availability.refreshAll()` or tests).
    /// `false` = known unavailable; absent key = unknown (not probed yet).
    func updateAvailability(_ snapshot: [String: Bool]) {
        lock.lock()
        for (id, available) in snapshot { availability[id] = available }
        lock.unlock()
    }

    func setAvailability(_ available: Bool, for providerId: String) {
        lock.lock(); availability[providerId] = available; lock.unlock()
    }

    /// Snapshot for UI labels / the provider picker.
    func availabilitySnapshot() -> [String: Bool] {
        lock.lock(); defer { lock.unlock() }
        return availability
    }

    /// Last known availability for one provider; nil = never probed.
    func availability(for providerId: String) -> Bool? {
        lock.lock(); defer { lock.unlock() }
        return availability[providerId]
    }

    // MARK: sessions (namespaced per provider — never mixed)

    func storedSessionId(for providerId: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        return sessionIds[providerId]
    }

    func setSessionId(_ sessionId: String, for providerId: String) {
        lock.lock(); sessionIds[providerId] = sessionId; lock.unlock()
    }

    /// Drop stored sessions (nil = all providers). UI "new conversation".
    func resetSessions(for providerId: String? = nil) {
        lock.lock()
        if let providerId = providerId {
            sessionIds[providerId] = nil
        } else {
            sessionIds.removeAll()
        }
        lock.unlock()
    }

    // MARK: resolution

    /// Candidate order for one send: the active provider first (if
    /// registered), then the user's providerOrder, then any registered
    /// providers not listed (safety net so a new adapter is never invisible).
    func candidateOrder() -> [String] {
        lock.lock(); defer { lock.unlock() }
        var order: [String] = []
        let active = settings.activeProviderId
        if byId[active] != nil { order.append(active) }
        for id in settings.providerOrder where byId[id] != nil && !order.contains(id) {
            order.append(id)
        }
        for entry in entries where !order.contains(entry.id) {
            order.append(entry.id)
        }
        return order
    }

    /// The provider `settings.activeProviderId` resolves to. An unknown or
    /// missing id falls back to the first candidate — a bad setting never
    /// blocks chat (REQ-CHAT-05).
    func activeProvider() -> (any ChatProvider)? {
        guard let first = candidateOrder().first else { return nil }
        return provider(withId: first)
    }

    /// Synchronous lock-guarded snapshot used by the async send loop, so no
    /// NSLock calls happen inside an async context.
    private func snapshotState() -> (ChatSettings, [String: any ChatProvider], [String: Bool]) {
        lock.lock()
        defer { lock.unlock() }
        let providers = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0.provider) })
        return (settings, providers, availability)
    }

    private func setCurrentProvider(_ id: String?) {
        lock.lock()
        currentProviderId = id
        lock.unlock()
    }

    // MARK: send with fallback

    /// One user turn through the registry (REQ-CHAT-05).
    ///
    /// Walks `candidateOrder()`:
    /// - providers known unavailable (snapshot `false`) are skipped, not
    ///   attempted;
    /// - a provider whose stream fails before emitting anything is silently
    ///   retried with the next provider (fallback along providerOrder);
    /// - a provider that fails AFTER streaming partial output ends the
    ///   stream with .error — splicing another provider's answer onto
    ///   half-streamed text would be worse than an honest error;
    /// - the first .done wins; its sessionId is stored under that provider's
    ///   id only (namespacing).
    ///
    /// If every provider is down/fails, one terminal .error is emitted.
    /// The registry never touches AppKit — the UI decides whether to hide.
    func send(_ request: ChatRequest) -> AsyncStream<ChatEvent> {
        let (stream, continuation) = AsyncStream<ChatEvent>.makeStream()
        let task = Task { [weak self] in
            await self?.runTurn(request, continuation)
            continuation.finish()
        }
        lock.lock()
        inflightSend = task
        lock.unlock()
        // Consumer dropped the stream (view gone, iteration abandoned):
        // tear the in-flight turn down instead of leaking it.
        continuation.onTermination = { [weak self] _ in
            self?.cancel()
        }
        return stream
    }

    /// Cancel the in-flight turn (Esc / click-away): cancels the registry
    /// task and the provider currently being tried.
    func cancel() {
        lock.lock()
        let task = inflightSend
        let providerId = currentProviderId
        inflightSend = nil
        currentProviderId = nil
        lock.unlock()
        // Mark the task cancelled FIRST: when the provider stream is torn
        // down below and runTurn resumes, it must observe the cancellation
        // and exit quietly — a user-initiated stop is not a provider error.
        task?.cancel()
        if let providerId = providerId, let provider = provider(withId: providerId) {
            provider.cancel()
        }
    }

    private func runTurn(_ request: ChatRequest,
                         _ continuation: AsyncStream<ChatEvent>.Continuation) async {
        let order = candidateOrder()
        guard !order.isEmpty else {
            continuation.yield(.error("chat unavailable: no providers registered"))
            return
        }
        let (snapshot, providers, availabilityNow) = snapshotState()

        for id in order {
            if Task.isCancelled { return }
            guard let provider = providers[id] else { continue }
            if availabilityNow[id] == false { continue }   // known down → skip

            setCurrentProvider(id)

            // Session id + config are resolved per provider here, never by
            // the caller: hermes session ids can only ever reach hermes.
            var effective = request
            effective.sessionId = request.sessionId ?? storedSessionId(for: id)
            effective.config = snapshot.configs[id] ?? request.config

            var sawChunk = false
            var failed = false
            var doneEvent: ChatEvent?

            for await event in provider.send(effective) {
                if Task.isCancelled {
                    provider.cancel()
                    setCurrentProvider(nil)
                    return
                }
                switch event {
                case .chunk:
                    sawChunk = true
                case .done:
                    doneEvent = event
                case .error:
                    failed = true
                case .thinking:
                    break
                }
                if doneEvent == nil && !failed {
                    continuation.yield(event)   // thinking + chunks pass straight through
                }
                if doneEvent != nil || failed { break }
            }

            if Task.isCancelled {
                setCurrentProvider(nil)
                return
            }

            if let doneEvent = doneEvent {
                if case .done(let sid, _) = doneEvent, let sid = sid, !sid.isEmpty {
                    setSessionId(sid, for: id)   // namespaced store
                }
                continuation.yield(doneEvent)
                setCurrentProvider(nil)
                return
            }

            if failed && sawChunk {
                // Partial output already streamed — do not splice another
                // provider's answer onto it.
                continuation.yield(.error("provider \"\(id)\" failed mid-stream"))
                setCurrentProvider(nil)
                return
            }
            // failed before any output, or stream ended without done →
            // silent fallback to the next candidate.
        }

        setCurrentProvider(nil)
        continuation.yield(.error("chat unavailable: no provider could answer (tried: \(order.joined(separator: ", ")))"))
    }
}

// MARK: - Composition root

extension ProviderRegistry {
    /// The two v1 providers (REQ-CHAT-04/06), registered in one place.
    /// App/UI code consumes the registry — it never constructs providers
    /// or branches on provider identity (ground rule 6).
    static func makeDefault(settings: ChatSettings = ChatSettings()) -> ProviderRegistry {
        let registry = ProviderRegistry(settings: settings)
        registry.register(OpenAICompatible())
        registry.register(HermesCLI())
        return registry
    }
}