import Foundation

// The single contract every chat provider implements (REQ-CHAT-06).
// UI (ChatBubble) and the registry only know this protocol — adding a
// provider (vLLM-shaped endpoint, Hermes CLI, future cloud APIs) is one
// adapter file + one registration line, never a UI rewrite.

/// Provider classes. `local` stays on this machine; `cloud` is explicit
/// per-provider opt-in with Keychain-stored keys (REQ-CHAT-07, not shipped in v1).
enum ProviderKind: String, Codable {
    case local
    case cloud
}

/// Stream events emitted while answering one message.
enum ChatEvent: Equatable {
    case thinking
    case chunk(String)
    case done(sessionId: String?, meta: [String: String])
    case error(String)
}

/// One user message plus conversation state for a provider `send`.
struct ChatRequest {
    var message: String
    var sessionId: String?          // nil = new conversation; provider decides continuation
    var config: ProviderConfig      // from Settings.chat.configs[providerId]

    init(message: String, sessionId: String? = nil, config: ProviderConfig = ProviderConfig()) {
        self.message = message
        self.sessionId = sessionId
        self.config = config
    }
}

protocol ChatProvider: AnyObject {
    /// Stable registry key, e.g. "openai-compatible" / "hermes-cli".
    var id: String { get }
    var displayName: String { get }
    var kind: ProviderKind { get }

    /// Cheap availability check — no model calls (REQ-CHAT-02).
    /// OpenAI-shaped: GET {endpoint}/models. Hermes: `hermes --version` exit 0.
    func probe() async -> Bool

    /// Stream one turn. `cancel()` stops an in-flight send.
    func send(_ request: ChatRequest) -> AsyncStream<ChatEvent>
    func cancel()
}

/// Provider ids registered in v1. Future cloud providers (REQ-CHAT-07) will
/// add ids here — e.g. "openai", "anthropic" — as new adapters, not edits.
enum ChatProviderID {
    static let openAICompatible = "openai-compatible"
    static let hermesCLI = "hermes-cli"
}
