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
| `assets/` | App icon sources, optional default sprites, and `Info.plist` template — data only, no code | yes |
| `scripts/` | Reproducible local build/run/package | yes |
| `tests/` | Pure-logic unit tests + runner pattern | yes |
| `artwork-h3/` | Local licensed pet artwork (runtime folders named by current app pet IDs); build copies only `motions.json` + runtime frames, excluding `source/` and `*.mp4` | **no** (MiniMax H3 licence; see `character-assets.md`) |
| `build/` | Build output (`shiibby`, `shiibby.app`) — generated | **no** (gitignore) |
| `dist/` | Optional disk-image package output | **no** (gitignore) |
| `*.app`, `.DS_Store` | Artifacts / macOS noise | **no** (gitignore) |

### Local artwork folders (`artwork-h3/`)

The top-level folder IDs are the canonical skin IDs used by `PetSkin` and by
`Resources/sprites/<id>/` in the built app. Current app roster:

| App name | Folder / skin ID |
|---|---|
| Shibby | `shibby` |
| Bernese | `bernese` |
| Border Collie | `border-collie` |
| Carrot | `carrot` |
| Bunny | `bunny` |
| Capybara | `capybara` |
| Penguin 3 | `penguin-3` |
| Seal | `seal` |

Each active folder contains `motions.json`, one numbered-PNG folder for each
runtime motion, a local `source/` directory, and a local preview MP4. The build
copies the manifest and frames only; it excludes `source/` and MP4s. Legacy
settings IDs `shiba`, `rabbit-plush-2`, and `rabbit-simple-2` are decoded as
`shibby`, `carrot`, and `bunny` respectively. Do not commit the local art: its
MiniMax H3 terms restrict distribution (see `character-assets.md`).
`artwork-h3/removed/` and stale root previews (`all-20-pets.png`,
`all-six-movements.png`, `all-three.mp4`, `pet-tab-cocoa.png`) were moved to
Finder Trash. Active per-pet `source/` and `preview.mp4` files remain as
provenance; they are not copied into the app.

Runtime data lives outside the repo, under
`~/Library/Application Support/shiibby/`:

| File | Owner | Format |
|------|-------|--------|
| `settings.json` | `src/settings/Settings.swift` | JSON with `schemaVersion`: rules, protected apps, chat provider config (active provider id, per-provider settings, safe-mode), behavior prefs |
| `settings.last-good.json` | `src/schedule/RuleStore.swift` | Mirror of the last good `settings.json`, used when that file is unusable (REQ-SYS-06) |
| `settings.recovered-<time>.json` | `src/schedule/RuleStore.swift` | Originals kept before an unreadable, partly recovered or outside-edited file is overwritten; never deleted by the app |
| `schedule-log.jsonl`, `.1.jsonl`, `.2.jsonl` | `src/schedule/AuditLog.swift` | JSONL, one entry per line with rail decisions + reasons; entries are never edited, files rotate at 1 MB |
| `chrome-instances.json` | `src/schedule/ChromeProfiles.swift` | Chrome instances shiibby launched: PID, start time, data folder |
| `chrome/<profile>/` | `src/schedule/ChromeProfiles.swift` | Data folder of each isolated Chrome instance |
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
| `StatusBarController.swift` | Status item (`house.fill` template icon), pulse hook for exit/entrance, dropdown of exactly 4 items: Focus session ▸ / Settings… / Hide / Quit | `NSStatusItem`, `NSMenu` | Only code that touches the menu bar. Focus session submenu lists upcoming fire-times + pause/resume + add rule (REQ-SCH-13) |

### `src/pet/` — everything that draws the pet → REQ-PET-01..03

| File | Owns | Key API / types | Notes |
|------|------|-----------------|-------|
| `PetWindow.swift` | Transparent `NSPanel` per screen: Dock+1 level (above the Dock band so a perched pet's feet stay visible), non-activating, all Spaces, mouse pass-through except pet rect | `NSPanel`, `NSWindow.Level`, `CGWindowLevelForKey` | Never key/main window; focus stealing is a phase-gate failure |
| `PetView.swift` | Drawing surface; sprite blit + flip + scale transitions | `NSView` (AppKit) | SwiftUI Canvas acceptable *inside* the view; window chrome stays AppKit |
| `PetSprite.swift` | Current picture-frame roster, `motions.json` loading, visible bounds, code-drawn fallback | `PetSkin`, `PetArtwork` | Folder IDs match the current Settings pet names; legacy saved IDs migrate on load |
| `PetArtwork.swift` | Decoded-frame cache, motion timing, and bounded visible-bounds cache | `CGImage`, `CGRect` | Bounds use motion/frame keys and never retain decoded images |
| `PetAnimator.swift` | 60 fps loop on a `.common`-mode `Timer` (monotonic clock, `systemUptime`) | `Timer` + `systemUptime` | Switched from `CVDisplayLink` so ticks keep firing during modal tracking loops / window drags. Sleep/wake safe by design (monotonic time, never wall-clock) |
| `PetController.swift` | Per-tick orchestration: drives the FSM↔view↔physics loop, maps behavior → animation + feet-anchored panel position on the Dock top, holds the `platformProvider` + `desktopIconProvider`, handles double-click dock-jump and drag re-anchoring to the screen under the feet | glue over `behavior/` + `physics/` + `pet/` | Added during M1/M2 — not in the original tree. The single render + positioning funnel between the FSM and the window |
| `PetContextMenu.swift` | Right-click menu on the pet: the manual meeting toggle | `NSMenu` | REQ-BEH-07; shown through `PetView.menu(for:)` |
| `DesktopIconReader.swift` | REQ-BEH-09 position source (option a): reads Finder desktop-icon frames via the Accessibility API, converts AX top-left-origin coords → global Cocoa; `DesktopIconCache` refreshes off the main thread (~3 s). Pure `platforms(from:screen:floorOffset:)` for screen-local mapping | `AXUIElement*`, `AXIsProcessTrusted` | **Never prompts without a user click** — `AXIsProcessTrusted()` only; empty when ungranted / Finder absent / nothing found, so the feature degrades to floor/Dock-only. User grants shiibby in System Settings ▸ Privacy & Security ▸ Accessibility to activate it |

### `src/behavior/` — what the pet does & when → REQ-BEH-01..07, REQ-MTG-03

| File | Owns | Notes |
|------|------|-------|
| `ActionMix.swift` | The user's odds for activities and little moments, and the weighted picks (REQ-BEH-14) | Pure logic; saved as `behavior.actionMix` |
| `BehaviorFSM.swift` | State machine + weighted random selection; states: idle (~77% dominant), walk-L/R, one-shots (cute/wave/jump/review), rest, corner-park/edge-hide, MenuBarExit/MenuBarEnter, FocusHidden, Hidden | Holds/exit timing pattern: entry 0.18 s, exit 0.32 s (desktop-pet-dog values) |
| `InteractionHandler.swift` | Click / double-click / drag translation (NSEvent → FSM calls); defers petting-gesture math to `PettingDetector` | Feeds FSM + physics; never mutates window level directly. The right-click menu is separate: `PetContextMenu.swift` |
| `PettingDetector.swift` | Petting-gesture math: ≥84 px cumulative back-and-forth within 1.25 s → fire; 12 s cooldown; pure value type | Extracted from InteractionHandler so the gesture is unit-tested headlessly (PettingDetector suite) |
| `FocusGuard.swift` | Instant auto-hide: keydown <3 s, media app frontmost, ≥98% fullscreen window | **Instant, never animated** — animation is for deliberate transitions only |
| `ExitAnimation.swift` | Menu-bar exit choreography (run → shrink-rise → pulse request) + entrance (gravity drop + squash via ThrowPhysics) | REQ-MTG-03; driven by MeetingState or manual hide; ~1.5–2.5 s exit / ~1 s entrance |
| `BubbleManager.swift` | Bubble queue, suppression flags (focus / meeting / drag / already-visible), show/hide timers | Single funnel for all bubble text (wellness, jokes, rule notices, chat status). `showUrgent` bypasses the queue and suppression for close warnings and storage failures |
| `WellnessNudger.swift` | Hourly stretch/water nudges, gated on input activity within last 5 min | Emits through BubbleManager only |

### `src/physics/` — motion after interaction → REQ-BEH-02, REQ-MTG-03

| File | Owns | Notes |
|------|------|-------|
| `ThrowPhysics.swift` | Gravity drop, throw velocity + spin, wall bounce (restitution ~0.2), landing squash ramp; also `Platform` support (REQ-BEH-09: land on the highest platform top crossed while over its span, else the floor) | **Shipped constants (softened from the clawd-on-desk reference per REQ-BEH-02): g = 560 px/s², max fall 1200 px/s, per-step clamp 1/30 s.** Also powers the entrance animation — keep it generic (no meeting knowledge inside) |

### `src/schedule/` — enforcement core → REQ-SCH-01..15

| File | Owns | Notes |
|------|------|-------|
| `RuleStore.swift` | Rule CRUD and the ONLY writer of `settings.json`: backup, keeping originals, read-only mode for newer files (REQ-SYS-06), idempotence keys (`rule id + date`), when a rule was last switched on or edited (REQ-SCH-17) | Reference seeds: Slack 09:00 open / 18:00 close daily; Chrome profile open 09:00 / close 18:30 weekdays |
| `AppCatalog.swift` | Live enumeration of installed + running apps (`NSWorkspace`); bundleId ↔ displayName resolution; feeds the rule editor's app picker | REQ-SCH-14. Any app installed after launch appears in the picker with no code change; missing app at fire time → rule pauses `app-not-found`, auto-resumes on reinstall |
| `ActionRegistry.swift` | ActionHandler registry: v1 registers `open`, `close`; engine dispatches by action string, never a hardcoded switch. Also hosts the ScopeResolver registry (v1: `wholeApp`, `chromeProfile`) | REQ-SCH-15. Future actions (`minimize`, `quit-profile`, …) and scopes = new registrations, engine untouched |
| `ScheduleEngine.swift` | Wall-clock tick (30 s), fire pipeline orchestration, wake re-anchor + catch-up window (default 10 min, else `missed-during-sleep`), next-occurrence rule for edits, 10 s close warning | The ONLY wall-clock-aware module; injectable clock for tests |
| `SafetyRails.swift` | Rail pipeline in strict order: 1 allowlist → 2 protection list → 3 dry-run → 4 target-check → 5 meeting guard → 6 typing deferral → execute; 7/8 live in UndoBar/AuditLog | Order is contractual — pipeline-order unit test required. Meeting-guard step is stubbed until M4 wires MeetingState |
| `AppExecutor.swift` | Open (`NSWorkspace` / `open -na` with args) + close (graceful `terminate()` → 10 s grace → force only on opt-in); blocked-by-dialog → defer, never kill | The ONLY module that opens/closes apps. Protection list enforced here too (defense in depth) |
| `ChromeProfiles.swift` | Mechanism A: isolated instances (`--user-data-dir` per profile → separate PID → terminate closes exactly that profile); mechanism B: window-sweep (beta label); detection of which mechanism a rule uses | Tracking survives a restart; PID, start time and data folder are re-verified before every close. Built after spike 3.0 in plan.md; re-verify at every macOS/Chrome major upgrade |
| `ProcessIdentity.swift` | Reads a process's start time and arguments (`sysctl`) behind the `ProcessInspecting` seam | Read-only; used by ChromeProfiles |
| `UndoBar.swift` | 60 s undo window after every close; relaunches exactly what this action closed, in order; consumed after use | Rail 6 |
| `AuditLog.swift` | JSONL at `schedule-log.jsonl`; every firing: timestamp, rule, intended action, each rail decision + reason, result, undo availability; last-100 view source | Rail 8. Entries are only appended, no edit API exists; rotates at 1 MB keeping two archives, and reports write failures |

### `src/meeting/` — detection & auto-hide state → REQ-MTG-01/02, REQ-BEH-07

| File | Owns | Notes |
|------|------|-------|
| `MeetingDetector.swift` | Signal sources in priority order: manual toggle (contract-grade) → window-title patterns (defaults "Huddle"/"Calling", user-editable per app) → frontmost-app + pattern → optional camera/mic probing (exploratory, off by default, behind a settings toggle); `MeetingProtection` = on / off / missing Screen Recording permission (REQ-MTG-04) | Built against a mockable signal interface so any app with a "Huddle" window works as a test double (Slack itself is not installed on the dev machine) |
| `MeetingState.swift` | Active flag, 60 s end-debounce for detected meetings (manual ones last until turned off), hooks: ExitAnimation trigger, BubbleManager queueing, WellnessNudger pause, SafetyRails rail-5 arm/disarm | Single source of truth for "are we in a meeting" |

### `src/chat/` — retained provider registry; chat UI currently hidden → REQ-CHAT-01..07

| File | Owns | Notes |
|------|------|-------|
| `ChatProvider.swift` | Provider protocol: `id`, `displayName`, `kind` (local/cloud), `probe()`, `send(message, sessionId, config) → AsyncStream<ChatEvent>`, `cancel()`; `ChatEvent` = thinking / chunk(text) / done(sessionId, meta) / error | The single contract every provider implements; UI and registry only know this protocol |
| `ProviderRegistry.swift` | Adapter registration, active-provider selection, fallback order, per-provider namespaced session ids, provider status aggregation | Switching providers = settings change, no restart (REQ-CHAT-05/06) |
| `providers/OpenAICompatible.swift` | Provider 1: OpenAI-shaped SSE streaming client (default `http://192.168.1.209:9000/v1`; models via `/v1/models`) | Also covers LM Studio, Ollama, and any future OpenAI-shaped local server. The only place shiibby opens a socket |
| `providers/HermesCLI.swift` | Provider 2: subprocess `hermes chat -q "<msg>" --oneshot --format stream-json` (+ `--resume <session_id>` from previous `result`, optional `--safe-mode`); NDJSON parser: `system/init` → thinking, `text` → stream chunks, `result` → capture session_id (+ tokens/duration footer) | Bridge live-verified 2026-12-10 on Hermes v0.23.6 incl. multi-turn recall. Never bundles or requires Hermes; absent CLI → provider disabled |
| `Availability.swift` | Per-provider probing: `GET /v1/models` (2 s timeout) + `hermes --version` exit-0; cadence launch / wake / 5 min while chat enabled; per-provider status for settings UI | Cheap probes only — no model calls in probing |
| `ChatBubbleController.swift` | 💬 badge on pet (only when active provider available), input bubble, streaming text view, active-provider label, thinking pose, Esc/click-away cancel, in-bubble "unavailable" note | Shares BubbleManager suppression flags |
| *(future)* `providers/OpenAI.swift`, `providers/Anthropic.swift`, `Keychain.swift` | Cloud adapters (ChatGPT API, Claude API) under the REQ-CHAT-07 policy: per-provider opt-in, Keychain keys, persistent "cloud" badge | NOT shipped in v1 — they are the reference example of what the registry extension point is for. Cursor is not viable (no public chat API) |

### `src/settings/` — persistence & UI → REQ-SYS-02

| File | Owns | Notes |
|------|------|-------|
| `Settings.swift` | JSON model (`settings.json`; written only by `RuleStore`), `schemaVersion` + additive migrations, defaults, reset-to-defaults; covers rules, protected apps, chat provider config (active provider, per-provider settings, safe-mode), behavior prefs | Codable; round-trip + migration unit tested |
| `SettingsFile.swift` | Reads `settings.json` piece by piece, falls back to the backup, detects newer schemas and reports what happened | Pure reading, never writes (REQ-SYS-06) |
| `Permissions.swift` | The two optional macOS permissions: wording, status, request, System Settings links, behind the `PermissionAccess` seam | The only place that can trigger a macOS prompt, and only from the Setup tab's buttons (REQ-SYS-07) |
| `ActionsTab.swift` | Settings ▸ Actions: percentage and slider per action (REQ-BEH-14) | Activities always total 100% |
| `SettingsRootView.swift` | SwiftUI tabs: Pet / Behavior / Actions / Schedule / Setup; Chat is hidden while `ChatSettings.isOffered` is false. Setup includes permissions and opt-in update checks | AppKit elsewhere; SwiftUI only here (conventions, scaffolding.md). Named `SettingsRootView`, not `SettingsWindow` |

## `assets/` — data only, no code

| Path | Owns |
|------|------|
| `icons/` | App icon source files; regenerated by `scripts/make-icons.py` |
| `sprites/` | Optional default sprite directory; currently empty. Runtime illustrated pets come from local `artwork-h3/` when available |
| `Info.plist` | Bundle plist template: `LSUIElement=1`, `CFBundleIdentifier=local.shiibby`, `LSMinimumSystemVersion=13.0`, `NSHighResolutionCapable=1` |

## `scripts/` — reproducible local build

| Script | Does |
|--------|------|
| `build.sh` | `swiftc -O` over `src/*.swift`; assembles `.app`, copies app icon and local runtime artwork, then signs with `shiibby-local` when available |
| `setup-signing.sh` | One-time local signing identity; only `codesign` is trusted with the key. Its header explains how to replace an older one |
| `run.sh` | build + `pkill` old instance + launch |
| `test.sh` | compile every source and test → run the 24-suite runner headlessly |
| `make-dmg.sh` | optional drag-to-Applications disk image in `dist/`; `LOCAL_ARTWORK=0` omits local art |
| `package.sh` | zip the release artifact into `dist/`; `LOCAL_ARTWORK=0` omits local art |
| `make-icons.py`, `shrink-artwork.py` | app-icon generation and local runtime PNG size reduction |
| `verify/` | throwaway live-probe harnesses (chat endpoint, mock OpenAI server) — not part of the build/test path |

## `tests/` — pure-logic unit tests

Runnable via `swiftc` + a test main (no Xcode test runner). `tests/main.swift` is
the only top-level runner; each suite file exposes `run<Name>Tests() -> [String]`.
Shipped suites (24 green via `scripts/test.sh`):

| File | Covers |
|------|--------|
| `BehaviorFSMTests.swift` | Transition legality, weighting distribution, hold timings, dock-jump + idle fidget (REQ-BEH-08) |
| `CorePhysicsTests.swift` | Drop height → landing squash, throw/bounce integration, interaction-detector reset |
| `PetArtworkTests.swift` | Current pet roster, legacy ID migration, complete artwork validation, motion timing, and visible-bounds caching |
| `UpdateCheckerTests.swift` | Version comparison, release parsing, expected-repository URL validation, and error states |
| `PlatformTests.swift` | Platform physics + FSM: land-on / miss-through / highest-wins / stand / drop / constrained stroll (REQ-BEH-09) |
| `DockFloorTests.swift` | True-floor Dock model: auto-mount / walk-off drop / fidget on Dock vs icon / menu-bar step-down / floor-only regression (REQ-BEH-08 revised) |
| `KeepAwakeTests.swift` | Keep awake (built-in caffeinate): settings round-trip + legacy-JSON default-off + IOKit manager lifecycle (REQ-BEH-12) |
| `ActivityTests.swift` | Activities: random start, fit on screen, interruption, hill and swing exits, settings, action odds (REQ-BEH-13, REQ-BEH-14) |
| `PanelLevelTests.swift` | Dock-perch z-order (pet = Dock+1, overlays = Dock+2) |
| `ScheduleEngineTests.swift` | Firing with injected clock, idempotence, catch-up, edits after today's time, close warning, registry dispatch, app-not-found pause/resume, Chrome re-adoption, process identity |
| `SafetyRailsTests.swift` | Rail pipeline order + per-rail verdicts |
| `SettingsRecoveryTests.swift` | Bad rules/sections, backup, kept originals, newer schema, failed saves (REQ-SYS-06) |
| `PermissionsTests.swift` | Setup tab logic with a fake: first launch only, live status, no prompts without a click (REQ-SYS-07) |
| `AuditLogTests.swift` | JSONL format, rotation, write failures; `setup-signing.sh` key trust |
| `AppCatalogTests.swift` | Live app enumeration + bundleId resolution |
| `LogicTests.swift` | Meeting state, protection status, right-click menu; settings persistence + `mergedForSave` save-merge ownership (REQ-SCH-16) |
| `ChatTests.swift` | Chat gating + registry routing |
| `ProviderRegistryTests.swift` | Provider registry + availability |
| `HermesCLIProviderTests.swift` | NDJSON parsing (init/text/result), session-id capture, `--resume` assembly, timeout/absent-CLI paths |
| *(embedded)* | PettingDetector, ExitAnimation, MeetingState, WellnessNudger suites run from `main.swift` |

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
   shiibby opens sockets only through an enabled chat provider or the explicit
   update-check button. Cloud adapters additionally follow
   the REQ-CHAT-07 policy (opt-in, Keychain keys, "cloud" badge).
6. **Does it persist?** → model in `src/settings/Settings.swift` (JSON with
   schemaVersion migration) or `src/schedule/AuditLog.swift` (rotating
   JSONL). No new files under Application Support without a docs update.
7. **Does it touch the menu bar?** → `src/app/StatusBarController.swift` only.
8. **New requirement?** → docs first: add REQ-* to `requirements.md`, task rows
   to `plan.md`, then code. Keep the mapping table in scaffolding.md in sync.

If a change doesn't fit any rule, it probably belongs in `src/app/` as glue —
and if it needs more than glue, the folder map needs a docs revision first.
