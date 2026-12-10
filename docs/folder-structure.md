# Shiibby Folder Structure Breakdown

Per-node reference for the target repo. The canonical tree lives in
[scaffolding.md](scaffolding.md); this file explains what every folder and file
owns, who depends on it, and **where new code goes**. Update both files together
when the layout changes.

## Top level

| Path | Role | In git? |
|------|------|---------|
| `README.md` | Project overview + doc index | yes |
| `docs/` | Design source of truth: scaffolding, folder-structure, wireframes, requirements, plan, roadmap | yes |
| `src/` | All Swift application code (one module, no package manager) | yes |
| `assets/` | Sprites, sounds, `Info.plist` template — data only, no code | yes |
| `scripts/` | Reproducible local build/run/package | yes |
| `tests/` | Pure-logic unit tests + runner pattern | yes |
| `build/` | Build output (`shiibby`, `shiibby.app`) — generated | **no** (gitignore) |
| `*.app`, `.DS_Store` | Artifacts / macOS noise | **no** (gitignore) |

Runtime data lives outside the repo, under
`~/Library/Application Support/shiibby/`:

| File | Owner | Format |
|------|-------|--------|
| `settings.json` | `src/settings/Settings.swift` | JSON with `schemaVersion`: rules, protected apps, chat provider config (active provider id, per-provider settings, safe-mode), behavior prefs |
| `schedule-log.jsonl` | `src/schedule/AuditLog.swift` | Append-only JSONL, one firing per line with rail decisions + reasons |
| Keychain (future) | `src/chat/Keychain.swift` (REQ-CHAT-07, not v1) | Cloud provider API keys only — never in settings.json |

## `src/` — application code

Dependency direction (no cycles; lower layers never import upper ones):

```
main.swift → AppDelegate → StatusBarController ─┐
                     ↓                          │
        ┌───────────┼──────────────┐            │
     pet/       behavior/       settings/  ←────┘ (reads/writes only)
                     │
        ┌────────────┼─────────────┬────────────┐
    physics/     schedule/      meeting/     chat/
                     │                        │
                (AppExecutor,           (ProviderRegistry →
                 ChromeProfiles,         adapter subprocess/
                 AppCatalog)             socket per provider kind)
```

Rule of thumb: `app/` orchestrates; `behavior/` decides *when*; `schedule/`,
`meeting/`, `chat/` decide *what/with whom*; `pet/` + `physics/` only draw and
move. UI code never spawns processes — that goes through `AppExecutor` or a
chat provider adapter (plan.md ground rule 4).

### `src/main.swift`
Entry point. Creates `NSApplication`, sets activation policy from
`AppDelegate`, runs. No logic.

### `src/app/` — process lifecycle & menu-bar presence → REQ-SYS-01/03

| File | Owns | Key API / types | Notes |
|------|------|-----------------|-------|
| `AppDelegate.swift` | Lifecycle, `LSUIElement` setup, single-instance enforcement, login item | `NSApplicationDelegate`, `SMAppService` (M4) | Owns the object graph; wires behavior/schedule/meeting/chat controllers |
| `StatusBarController.swift` | Status item (dog.fill template icon), pulse hook for exit/entrance, dropdown of exactly 4 items: Focus session ▸ / Settings… / Hide / Quit | `NSStatusItem`, `NSMenu` | Only code that touches the menu bar. Focus session submenu lists upcoming fire-times + pause/resume + add rule (REQ-SCH-13) |

### `src/pet/` — everything that draws the pet → REQ-PET-01..03

| File | Owns | Key API / types | Notes |
|------|------|-----------------|-------|
| `PetWindow.swift` | Transparent `NSPanel` per screen: Dock+1 level (above the Dock band so a perched pet's feet stay visible), non-activating, all Spaces, mouse pass-through except pet rect | `NSPanel`, `NSWindow.Level`, `CGWindowLevelForKey` | Never key/main window; focus stealing is a phase-gate failure |
| `PetView.swift` | Drawing surface; sprite blit + flip + scale transitions | `NSView` (AppKit) | SwiftUI Canvas acceptable *inside* the view; window chrome stays AppKit |
| `PetSprite.swift` | Frame atlas loading; animation table (row / frames / fps per behavior); skin = atlas + table | — | Skin switch (M4) swaps atlas + table at runtime, no restart |
| `PetAnimator.swift` | 60 fps loop on `CVDisplayLink`, monotonic clock | `CVDisplayLink` | Sleep/wake safe by design (monotonic time, never wall-clock) |

### `src/behavior/` — what the pet does & when → REQ-BEH-01..07, REQ-MTG-03

| File | Owns | Notes |
|------|------|-------|
| `BehaviorFSM.swift` | State machine + weighted random selection; states: idle (~77% dominant), walk-L/R, one-shots (cute/wave/jump/review), rest, corner-park/edge-hide, MenuBarExit/MenuBarEnter, FocusHidden, Hidden | Holds/exit timing pattern: entry 0.18 s, exit 0.32 s (desktop-pet-dog values) |
| `InteractionHandler.swift` | Click / double-click / petting (84 px · 1.25 s · 12 s cooldown) / drag / right-click menus | Feeds FSM + physics; never mutates window level directly |
| `FocusGuard.swift` | Instant auto-hide: keydown <3 s, media app frontmost, ≥98% fullscreen window | **Instant, never animated** — animation is for deliberate transitions only |
| `ExitAnimation.swift` | Menu-bar exit choreography (run → shrink-rise → pulse request) + entrance (gravity drop + squash via ThrowPhysics) | REQ-MTG-03; driven by MeetingState or manual hide; ~1.5–2.5 s exit / ~1 s entrance |
| `BubbleManager.swift` | Bubble queue, suppression flags (focus / meeting / drag / already-visible), show/hide timers | Single funnel for all bubble text (wellness, jokes, rule notices, chat status) |
| `WellnessNudger.swift` | Hourly stretch/water nudges, gated on input activity within last 5 min | Emits through BubbleManager only |

### `src/physics/` — motion after interaction → REQ-BEH-02, REQ-MTG-03

| File | Owns | Notes |
|------|------|-------|
| `ThrowPhysics.swift` | Gravity drop, throw velocity + spin, wall bounce (restitution ~0.2), landing squash ramp | Constants family derived from clawd-on-desk (`gravity.js`): g = 2800 px/s², max fall 2400 px/s, 16 ms frame. Also powers the entrance animation — keep it generic (no meeting knowledge inside) |

### `src/schedule/` — enforcement core → REQ-SCH-01..15

| File | Owns | Notes |
|------|------|-------|
| `RuleStore.swift` | Rule model (`<app> → open|close → days → HH:MM`, `force`, `maxDefer`, per-rule toggles), `schemaVersion` + additive migrations, JSON persistence, idempotence keys (`rule id + date`), disabled-by-default seed rules | Reference seeds: Slack 09:00 open / 18:00 close daily; Chrome profile close weekdays 18:30 |
| `AppCatalog.swift` | Live enumeration of installed + running apps (`NSWorkspace`); bundleId ↔ displayName resolution; feeds the rule editor's app picker | REQ-SCH-14. Any app installed after launch appears in the picker with no code change; missing app at fire time → rule pauses `app-not-found`, auto-resumes on reinstall |
| `ActionRegistry.swift` | ActionHandler registry: v1 registers `open`, `close`; engine dispatches by action string, never a hardcoded switch. Also hosts the ScopeResolver registry (v1: `wholeApp`, `chromeProfile`) | REQ-SCH-15. Future actions (`minimize`, `quit-profile`, …) and scopes = new registrations, engine untouched |
| `ScheduleEngine.swift` | Wall-clock tick (30 s), fire pipeline orchestration, wake re-anchor + catch-up window (default 10 min, else `missed-during-sleep`) | The ONLY wall-clock-aware module; injectable clock for tests |
| `SafetyRails.swift` | Rail pipeline in strict order: 1 allowlist → 2 protection list → 3 dry-run → 4 target-check → 5 meeting guard → 6 typing deferral → execute; 7/8 live in UndoBar/AuditLog | Order is contractual — pipeline-order unit test required. Meeting-guard step is stubbed until M4 wires MeetingState |
| `AppExecutor.swift` | Open (`NSWorkspace` / `open -na` with args) + close (graceful `terminate()` → 10 s grace → force only on opt-in); blocked-by-dialog → defer, never kill | The ONLY module that opens/closes apps. Protection list enforced here too (defense in depth) |
| `ChromeProfiles.swift` | Mechanism A: isolated instances (`--user-data-dir` per profile → separate PID → terminate closes exactly that profile); mechanism B: window-sweep (beta label); detection of which mechanism a rule uses | Built after spike 3.0 in plan.md; re-verify at every macOS/Chrome major upgrade |
| `UndoBar.swift` | 60 s undo window after every close; relaunches exactly what this action closed, in order; consumed after use | Rail 6 |
| `AuditLog.swift` | Append-only JSONL at `schedule-log.jsonl`; every firing: timestamp, rule, intended action, each rail decision + reason, result, undo availability; last-100 view source | Rail 8. Append-only — no truncate/edit API exists |

### `src/meeting/` — detection & auto-hide state → REQ-MTG-01/02, REQ-BEH-07

| File | Owns | Notes |
|------|------|-------|
| `MeetingDetector.swift` | Signal sources in priority order: manual toggle (contract-grade) → window-title patterns (defaults "Huddle"/"Calling", user-editable per app) → frontmost-app + pattern → optional camera/mic probing (exploratory, off by default, behind a settings toggle) | Built against a mockable signal interface so any app with a "Huddle" window works as a test double (Slack itself is not installed on the dev machine) |
| `MeetingState.swift` | Active flag, 60 s end-debounce, hooks: ExitAnimation trigger, BubbleManager queueing, WellnessNudger pause, SafetyRails rail-5 arm/disarm | Single source of truth for "are we in a meeting" |

### `src/chat/` — optional chat, provider registry → REQ-CHAT-01..07

| File | Owns | Notes |
|------|------|-------|
| `ChatProvider.swift` | Provider protocol: `id`, `displayName`, `kind` (local/cloud), `probe()`, `send(message, sessionId, config) → AsyncStream<ChatEvent>`, `cancel()`; `ChatEvent` = thinking / chunk(text) / done(sessionId, meta) / error | The single contract every provider implements; UI and registry only know this protocol |
| `ProviderRegistry.swift` | Adapter registration, active-provider selection, fallback order, per-provider namespaced session ids, provider status aggregation | Switching providers = settings change, no restart (REQ-CHAT-05/06) |
| `providers/OpenAICompatible.swift` | Provider 1: OpenAI-shaped SSE streaming client (default `http://192.168.1.209:9000/v1`; models via `/v1/models`) | Also covers LM Studio, Ollama, and any future OpenAI-shaped local server. The only place shiibby opens a socket |
| `providers/HermesCLI.swift` | Provider 2: subprocess `hermes chat -q "<msg>" --oneshot --format stream-json` (+ `--resume <session_id>` from previous `result`, optional `--safe-mode`); NDJSON parser: `system/init` → thinking, `text` → stream chunks, `result` → capture session_id (+ tokens/duration footer) | Bridge live-verified 2026-12-10 on Hermes v0.23.6 incl. multi-turn recall. Never bundles or requires Hermes; absent CLI → provider disabled |
| `Availability.swift` | Per-provider probing: `GET /v1/models` (2 s timeout) + `hermes --version` exit-0; cadence launch / wake / 5 min while chat enabled; per-provider status for settings UI | Cheap probes only — no model calls in probing |
| `ChatBubble.swift` | 💬 badge on pet (only when active provider available), input bubble, streaming text view, active-provider label, thinking pose, Esc/click-away cancel, in-bubble "unavailable" note | Shares BubbleManager suppression flags |
| *(future)* `providers/OpenAI.swift`, `providers/Anthropic.swift`, `Keychain.swift` | Cloud adapters (ChatGPT API, Claude API) under the REQ-CHAT-07 policy: per-provider opt-in, Keychain keys, persistent "cloud" badge | NOT shipped in v1 — they are the reference example of what the registry extension point is for. Cursor is not viable (no public chat API) |

### `src/settings/` — persistence & UI → REQ-SYS-02

| File | Owns | Notes |
|------|------|-------|
| `Settings.swift` | JSON model + load/save (`settings.json`), `schemaVersion` + additive migrations, defaults, reset-to-defaults; covers rules, protected apps, chat provider config (active provider, per-provider settings, safe-mode), behavior prefs | Codable; round-trip + migration unit tested |
| `SettingsWindow.swift` | SwiftUI tabbed window: Schedule / Chat (provider picker + per-provider config) / Pet-Behavior / About | AppKit elsewhere; SwiftUI only here (conventions, scaffolding.md) |

## `assets/` — data only, no code

| Path | Owns |
|------|------|
| `sprites/` | Per-skin animation atlases (webp/png) + animation tables (row/frames/fps). ≥2 skins at M4 |
| `sounds/` | Optional minimal UI blips only (non-goal: anything beyond that) |
| `Info.plist` | Bundle plist template: `LSUIElement=1`, `CFBundleIdentifier=local.shiibby`, `LSMinimumSystemVersion=13.0`, `NSHighResolutionCapable=1` |

## `scripts/` — reproducible local build

| Script | Does |
|--------|------|
| `build.sh` | `swiftc -O` over `find src -name '*.swift'` → assemble `.app` → copy plist/sprites → ad-hoc codesign (`codesign --force --sign -`) |
| `run.sh` | build + launch |
| `package.sh` | zip the release artifact |

## `tests/` — pure-logic unit tests

Runnable via `swiftc` + a test main (no Xcode test runner). Current plan:

| File | Covers |
|------|--------|
| `BehaviorFSMTests.swift` | Transition legality, weighting distribution, hold timings |
| `ThrowPhysicsTests.swift` | Drop height → landing squash, throw/bounce integration |
| `ScheduleEngineTests.swift` | Firing with injected clock, idempotence, catch-up, rail pipeline order, deferral caps, schema migrations, registry dispatch, app-not-found pause/resume |
| `HermesCLIProviderTests.swift` | NDJSON fixture parsing (init/text/result), session-id capture, `--resume` arg assembly, timeout/absent-CLI paths |

## Where new code goes

Decision rules — apply in order:

1. **Does it draw or move pixels?** → `src/pet/` (drawing) or `src/physics/`
   (post-release motion). Nothing else may touch `NSPanel` or frame timing.
2. **Does it decide *when* something happens for the pet?** → `src/behavior/`.
3. **Does it open/close/inspect other apps?** → `src/schedule/AppExecutor.swift`
   (or `ChromeProfiles.swift` for profile scoping; `AppCatalog.swift` for
   enumerating what's installed). Never inline in UI code.
4. **Is it about meetings?** → `src/meeting/` (signals → `MeetingState`;
   state changes drive `ExitAnimation` + rail 5).
5. **Does it talk to a language model?** → `src/chat/providers/` as a new
   `ChatProvider` adapter + one registration line in `ProviderRegistry`.
   shiibby opens no sockets anywhere else. Cloud adapters additionally follow
   the REQ-CHAT-07 policy (opt-in, Keychain keys, "cloud" badge).
6. **Does it persist?** → model in `src/settings/Settings.swift` (JSON with
   schemaVersion migration) or `src/schedule/AuditLog.swift` (append-only
   JSONL). No new files under Application Support without a docs update.
7. **Does it touch the menu bar?** → `src/app/StatusBarController.swift` only.
8. **New requirement?** → docs first: add REQ-* to `requirements.md`, task rows
   to `plan.md`, then code. Keep the mapping table in scaffolding.md in sync.

If a change doesn't fit any rule, it probably belongs in `src/app/` as glue —
and if it needs more than glue, the folder map needs a docs revision first.
