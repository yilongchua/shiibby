# Shiibby Implementation Plan

How-to companion to [roadmap.md](roadmap.md) (what/when). This file is the
ordered, file-level work plan: every task lists the files it touches, the REQ
IDs it satisfies, and how it is verified. Docs remain the source of truth — if
a task here conflicts with `wireframes.md` / `requirements.md`, fix the docs
first, then the plan.

Folder/file semantics live in [folder-structure.md](folder-structure.md).

## 0. Ground rules

1. **Phase gates.** A phase is done only when its acceptance criteria (roadmap.md)
   pass. M2 and M3 may run in parallel (both depend only on M1); M4 depends on
   both.
2. **Zero dependencies.** `swiftc` + Command Line Tools only. No SPM packages,
   no Homebrew libs, no bundled binaries (the Hermes bridge *uses* an installed
   `hermes` CLI, it never ships one).
3. **Docs-first.** Any behavior change lands in `docs/` before code.
4. **Every external-process interaction is wrapped.** UI/behavior code never
   spawns processes directly — it goes through `AppExecutor` (app open/close)
   or a chat provider adapter (e.g. `HermesCLI`). This keeps enforcement
   auditable and testable.
5. **Verification per task.** GUI pieces get a manual checklist entry; pure
   logic gets a unit test in `tests/`. Privacy claims get an `lsof` check.
6. **Registries over switches (extensibility contract).** Target apps are
   enumerated live (AppCatalog), actions/scopes dispatch through registries
   (ActionRegistry), chat providers plug into ProviderRegistry, and settings
   evolve via schemaVersion migrations. A future design change — new target
   app, new action, new chat provider — lands as a registry entry or a
   migration, never an engine rewrite (REQ-SCH-14/15, REQ-CHAT-06).

---

## Phase 0 — Build harness (~½ day)

Goal: an empty menu-bar app builds, signs, launches, and quits. Nothing user-
facing yet.

| # | Task | Files | REQ | Verify |
|---|------|-------|-----|--------|
| 0.1 | App skeleton: `NSApplication` bootstrap, `LSUIElement` activation policy, placeholder status item | `src/main.swift`, `src/app/AppDelegate.swift` | REQ-SYS-01 | compiles clean |
| 0.2 | Bundle plist template: `LSUIElement=1`, `CFBundleIdentifier=local.shiibby`, `LSMinimumSystemVersion=13.0`, `NSHighResolutionCapable` | `assets/Info.plist` | REQ-SYS-04 | `plutil -lint` passes |
| 0.3 | Build script: `swiftc -O` over `find src`, assemble `.app`, ad-hoc codesign | `scripts/build.sh` | REQ-SYS-04 | `bash scripts/build.sh` produces `build/shiibby.app`; `codesign -dv` shows adhoc |
| 0.4 | Run + package scripts | `scripts/run.sh`, `scripts/package.sh` | — | `run.sh` launches the app; icon visible in menu bar |
| 0.5 | Test harness pattern: one `tests/main.swift`-style runner compiled with the sources it tests | `tests/` (placeholder + pattern doc comment) | — | placeholder test runner exits 0 |

**Phase gate:** `scripts/run.sh` → app launches, status item visible, Quit works,
no Dock icon.

---

## Phase 1 — M1: MVP overlay pet (~2–3 days)

Depends on: Phase 0.

| # | Task | Files | REQ | Verify |
|---|------|-------|-----|--------|
| 1.1 | Transparent `NSPanel` overlay, one per screen: floating level, non-activating, all Spaces, ignores mouse except pet rect | `src/pet/PetWindow.swift` | REQ-PET-01 | panel never steals focus; visible over fullscreen apps |
| 1.2 | Drawing surface + procedural placeholder pet (simple shapes; atlas comes with the first real skin) | `src/pet/PetView.swift`, `src/pet/PetSprite.swift` | REQ-PET-02 | renders at 2× on Retina; flip + scale transitions work |
| 1.3 | 60 fps animation loop on `CVDisplayLink`, monotonic clock (`systemUptime`), frame table (row/frames/fps) | `src/pet/PetAnimator.swift` | REQ-PET-02 | loop survives sleep/wake without drift |
| 1.4 | Behavior FSM v0: idle + walk-left/right with weighted random selection; walk targets 140–360 px, ~42 px/s | `src/behavior/BehaviorFSM.swift` | REQ-BEH-01 | unit test: weighting distribution + transition legality |
| 1.5 | Status bar: `house.fill` template icon + dropdown of exactly 4 items (Focus session ▸ / Settings… / Hide / Quit) with ⌘, / ⌘H / ⌘Q | `src/app/StatusBarController.swift` | REQ-SYS-01 | menu shows only 4 top-level items; shortcuts work |
| 1.6 | Settings store v0: JSON load/save at `~/Library/Application Support/shiibby/settings.json`, sane defaults | `src/settings/Settings.swift` | REQ-SYS-02 | round-trip unit test (write → read → equal) |
| 1.7 | Click interaction: single click → random one-shot reaction (cute/wave/jump) | `src/behavior/InteractionHandler.swift` | REQ-BEH-02 (partial) | manual checklist |
| 1.8 | Wire assets dir into bundle (`Resources/sprites`), keep build script in sync | `assets/`, `scripts/build.sh` | REQ-PET-03 | bundle contains Resources after build |

**Phase gate (M1 acceptance, roadmap.md):** pet walks, click reacts, menubar
quits, no Dock icon, house icon visible, RAM < 50 MB (`Activity Monitor` /
`footprint`). REQ-PET-01/02, REQ-BEH-01, REQ-SYS-01/04.

---

## Phase 2 — M2: Behavior & physics (~2–3 days)

Depends on: Phase 1. Parallelizable with Phase 3.

| # | Task | Files | REQ | Verify |
|---|------|-------|-----|--------|
| 2.1 | Full FSM: add cute/wave/jump/review/rest rolls + hold durations (entry 0.18 s / exit 0.32 s pattern) | `src/behavior/BehaviorFSM.swift` | REQ-BEH-01 | FSM unit tests extended |
| 2.2 | Petting gesture: ≥84 px cumulative back-and-forth in 1.25 s → expectant; 12 s cooldown | `src/behavior/InteractionHandler.swift` | REQ-BEH-03 | unit test on synthetic pointer sequences |
| 2.3 | Drag + release: follow cursor, gravity drop (~560 px/s² → use clawd-derived 2800 px/s² family, tuned), landing squash; fast release → throw with spin, wall bounce, restitution | `src/physics/ThrowPhysics.swift`, `src/behavior/InteractionHandler.swift` | REQ-BEH-02 | physics integration tests (drop height → landing squash) |
| 2.4 | Corner behavior: park → 5 min ignored → edge hide with 24 px peek → hover hop-back (~0.8 s) | `src/behavior/BehaviorFSM.swift` | REQ-BEH-04 | manual checklist + FSM test |
| 2.5 | Focus guard: keydown <3 s, media app frontmost, ≥98% fullscreen window → instant hide; restore on clear unless manually hidden | `src/behavior/FocusGuard.swift` | REQ-BEH-05 | manual checklist (type during walk → pet gone; stop → back) |
| 2.6 | Bubble manager: queue, suppression flags (focus/meeting/drag/visible), show/hide timers | `src/behavior/BubbleManager.swift` | REQ-BEH-06 (infra) | unit test on queue ordering + suppression |
| 2.7 | Wellness nudges: hourly, gated on input activity within last 5 min | `src/behavior/WellnessNudger.swift` | REQ-BEH-06 | manual checklist (activity → nudge fires; idle → suppressed) |
| 2.8 | Manual meeting-mode toggle on pet right-click (instant hide for now; animation lands in M4) | `src/behavior/InteractionHandler.swift`, `src/meeting/MeetingState.swift` | REQ-BEH-07 | toggle hides + suppresses bubbles until off |
| 2.9 | Dock perch & jump-off: floor = Dock top (`visibleFrame` bottom inset, controller-side; FSM floor stays 0); `beginDockJump()` physical leap (380 px/s lift + 70–160 px/s drift, lands with squash); autonomous ~10% at walk ends + idle fidget leap after 30–90 s cumulative perch idle (`dockJumpWait` accrues only while grounded + `.idle`, pauses on walks/hidden, re-rolls after each leap, `resetsIgnoredTimers: false` so it never starves corner-park/edge-hide) + double-click trigger; pet panel level = Dock+1 (feet draw over the Dock band), bubbles/chat/undo bar = Dock+2 | `src/pet/PetController.swift`, `src/behavior/BehaviorFSM.swift`, `src/pet/PetWindow.swift` | REQ-BEH-08 | FSM unit tests (launch/land/gate) + window-level tests + live Dock-top screenshot (feet visible on Dock top) |
| 2.10 | Platform perching (icon tops): physics lands a falling body on the **highest** platform top it crosses while over its span (else the floor); the pet stands and takes a **constrained stroll** within the span; it **drops** when the surface beneath vanishes. Surfaces arrive as a `[Platform]` list via `PetController.platformProvider` (screen-local y-up, y=0 at the floor). With an empty provider the feature is inert and v0 is unchanged | `src/physics/ThrowPhysics.swift`, `src/behavior/BehaviorFSM.swift`, `src/pet/PetController.swift` | REQ-BEH-09 | Platform physics + FSM unit tests (land-on / miss-through / highest-wins / stand / drop / constrained-stroll) |
| 2.11 | Desktop-icon position source (REQ-BEH-09, option a — opt-in Accessibility): `DesktopIconReader` reads Finder desktop-icon frames via the Accessibility API (`AXUIElementCreateApplication` on Finder → bounded recursive icon collection, skipping titled Finder windows), converts them to global Cocoa rects; `PetController` maps those to screen-local `Platform`s each tick (home screen, above the floor). **Never prompts without a user click** (`AXIsProcessTrusted()` only); empty list when ungranted / Finder-absent / empty-read → feature inert. Frames cached + refreshed off the main thread (~3 s) so the per-tick provider stays cheap. A Behavior-tab toggle (`behavior.iconPerching`, default on) gates it and stops the AX poll when off | `src/pet/DesktopIconReader.swift`, `src/pet/PetController.swift`, `src/app/AppDelegate.swift`, `src/settings/Settings.swift`, `src/settings/SettingsRootView.swift` | REQ-BEH-09 | unit tests: global→local conversion + untrusted→empty degradation; live: grant Accessibility → pet perches on icon tops (one-time NSLog reports trusted + icon count) |
| 2.12 | Keyboard control (REQ-BEH-10): ← / → arrow = directional walk nudge (chains under key-repeat; keyUp → prompt stop via `arrowStop`), ↑ = jump (`beginDockJump` in facing dir). AppDelegate's global key monitor forwards arrow down/up → `PetController.handleArrowDown/Up` → `BehaviorFSM.arrowWalk/arrowStop`; arrows bypass the typing signal so control never triggers focus-hide. Needs Accessibility (same grant as REQ-BEH-09); no-ops without it. Toggle `behavior.keyboardControl` (default on) | `src/app/AppDelegate.swift`, `src/pet/PetController.swift`, `src/behavior/BehaviorFSM.swift`, `src/settings/Settings.swift`, `src/settings/SettingsRootView.swift` | REQ-BEH-10 | FSM unit test (arrowWalk sets walk+facing+target; arrowStop→idle; jump mid-air rejected) + settings round-trip |
| 2.13 | Double jump + arrow combo (REQ-BEH-11): ↑ mid-air → `tryDoubleJump` adds one extra `dockJumpLift` impulse (max 2 per airtime via `jumpCount`, reset on settle); ←/→ chained presses build `arrowCombo` — each press within the 0.7 s window in the same direction triples step + arrow-walk speed via `arrowStepMultiplier` (capped 9×), resetting on pause / direction change / `arrowStop`. Gated by `behavior.keyboardControl` + Accessibility like REQ-BEH-10 | `src/behavior/BehaviorFSM.swift`, `src/pet/PetController.swift` | REQ-BEH-11 | FSM unit tests (double jump fires then caps; `arrowStepMultiplier` = 1/3/9/capped) |
| 2.14 | True-floor Dock fix (REQ-BEH-08 revised): floor = true screen bottom everywhere — `render`/`init`/drag/re-anchor drop the global `dockFloorOffset`; the Dock becomes a **mountable `Platform`** (`Platform.mountable`) whose x-span comes from `DockPanelReader` (Dock process AX `AXList` frame — `visibleFrame`/CGWindowList report the full-screen container and cannot localise the panel), cached off-main by `DockPanelCache` (~5 s, not gated by the perching toggle); a grounded pet entering the span **auto-hops** up (`applyAutoMount`, lift sized to clear top +24 px) and walking off the edge drops via existing `applyPlatformSupport`; fidget accrues on floor **or** mountable platform (icon tops still never); `menuBarRun` steps down to the floor when it leaves a perch. No AX / hidden / side Dock → no platform → floor-only, never floats | `src/pet/DockPanelReader.swift` (new), `src/physics/ThrowPhysics.swift`, `src/behavior/BehaviorFSM.swift`, `src/pet/PetController.swift`, `src/app/AppDelegate.swift` | REQ-BEH-08 | FSM unit tests (auto-mount on/off, walk-off drop, fidget Dock vs icon, menu-bar step-down, floor-only regression) + live: dog stands on the Dock pill and walks the desktop floor beside it |
| 2.15 | Keep awake / built-in caffeinate (REQ-BEH-12): `KeepAwakeManager` holds `PreventUserIdleSystemSleep` + `PreventUserIdleDisplaySleep` IOKit assertions — the exact pair `caffeinate -i -d` creates (verified via `pmset -g assertions`; `PreventDisplaySleep` is rejected for user processes), idempotent activate/release, named "shiibby keep-awake"; `behavior.keepAwakeEnabled` (default off) added to all four Codable sites; toggle in Settings ▸ Behavior; applied at launch + every save, released at terminate | `src/app/KeepAwakeManager.swift` (new), `src/settings/Settings.swift`, `src/settings/SettingsRootView.swift`, `src/app/AppDelegate.swift` | REQ-BEH-12 | settings round-trip + legacy-JSON default-off + manager lifecycle unit tests; live: `pmset -g assertions` shows shiibby's two assertions while the toggle is on |
| 2.16 | Activities (REQ-BEH-13): `Behavior.activity(Activity)` with random start, night preference, fit-on-screen and interruption in `BehaviorFSM`; optional artwork motions `eat drink sleep swing hill tail` with `canvas` and `exit` in `motions.json`; the pet window grows to fit the prop; a second click-through window holds the scene being left while it fades; `behavior.activitiesEnabled` (default on); right-click entries | `src/behavior/BehaviorFSM.swift`, `src/pet/PetArtwork.swift`, `src/pet/PetController.swift`, `src/pet/PetSprite.swift`, `src/pet/PetView.swift`, `src/pet/PetContextMenu.swift`, `src/settings/Settings.swift`, `src/settings/SettingsRootView.swift`, `src/app/AppDelegate.swift` | REQ-BEH-13 | `ActivityTests` + `PetArtworkTests` section 2b |
| 2.17 | Action odds (REQ-BEH-14): `ActionMix` holds the activity shares and little-moment chances and makes the picks for `BehaviorFSM`; Settings ▸ Actions edits it with sliders | `src/behavior/ActionMix.swift`, `src/behavior/BehaviorFSM.swift`, `src/settings/ActionsTab.swift`, `src/settings/Settings.swift`, `src/settings/SettingsRootView.swift`, `src/pet/PetController.swift` | REQ-BEH-14 | `ActivityTests` sections 2b–2c |

**Phase gate (M2 acceptance):** REQ-BEH-01..08 checklist passes; never steals
focus; hides while typing, returns after; pet stands on the Dock top, not in it.

> **Position source — RESOLVED 2026-12-11 (operator chose option a, opt-in
> Accessibility).** `DesktopIconReader` reads Finder desktop-icon frames via the
> Accessibility API, converts them to global Cocoa rects, and `PetController`
> maps them to screen-local `Platform`s each tick. shiibby **never prompts without a user click** — it
> checks `AXIsProcessTrusted()` only; until the user adds shiibby under System
> Settings ▸ Privacy & Security ▸ Accessibility (or if Finder is absent / the
> read is empty) the provider returns `[]` and the pet keeps its floor/Dock
> perch. Options (b) `.DS_Store` parse and (c) manual placement are not pursued.

---

## Phase 3 — M3: Schedule enforcement (~4–5 days)

Depends on: Phase 1 only (parallel with Phase 2). This is the differentiator —
highest rail coverage required.

| # | Task | Files | REQ | Verify |
|---|------|-------|-----|--------|
| 3.0 | **Spike first:** verify Chrome profile isolation actually works — launch two `open -na "Google Chrome" --args --user-data-dir=<dir>` instances, confirm separate PIDs and that terminating one leaves the other (and main Chrome) untouched. Record findings in wireframes §5 before building 3.5. | scratch only | REQ-SCH-04 | spike log committed to `docs/wireframes.md` notes |
| 3.1 | Rule model + `schemaVersion` + additive migrations + JSON persistence + idempotence keys (`rule id + date`) | `src/schedule/RuleStore.swift`, `src/settings/Settings.swift` | REQ-SCH-01/15 | unit tests: one-run-per-day, persistence round-trip, v1→v2 migration fixture |
| 3.2 | AppCatalog: live installed/running-app enumeration (`NSWorkspace`) for the rule picker; bundleId ↔ displayName resolution; per-rule `app-not-found` pause/resume | `src/schedule/AppCatalog.swift` | REQ-SCH-14 | unit test: app installed after launch appears in picker; missing app pauses rule with log, reinstall resumes |
| 3.3 | ActionRegistry + ScopeResolver registries: register `open`/`close` handlers and `wholeApp`/`chromeProfile` resolvers; engine dispatches by registry lookup, no hardcoded switch | `src/schedule/ActionRegistry.swift`, `src/schedule/ScheduleEngine.swift` | REQ-SCH-15 | unit test: registering a stub action makes the engine dispatch to it; unknown action → skip with log |
| 3.4 | Schedule engine: wall-clock tick (30 s), fire pipeline, catch-up window on wake (default 10 min, `missed-during-sleep` otherwise) | `src/schedule/ScheduleEngine.swift` | REQ-SCH-01/12 | unit tests with injected clock: fire, idempotence, catch-up |
| 3.5 | App executor: open via `NSWorkspace` / `open -na` with args; close graceful-first (`terminate()`), 10 s grace, force only on `force: true`; blocked-by-dialog → defer, never kill | `src/schedule/AppExecutor.swift` | REQ-SCH-02/03 | manual: closes a disposable app gracefully |
| 3.6 | Safety rails pipeline in strict order: allowlist → protection → dry-run → target-check → meeting guard (stubbed) → typing deferral → execute | `src/schedule/SafetyRails.swift` | REQ-SCH-05..08/10 | unit test per rail + pipeline-order test |
| 3.7 | Chrome profile scope: isolated-instance mechanism A (per spike 3.0), mechanism-B window-sweep labeled beta; rule editor shows which | `src/schedule/ChromeProfiles.swift` | REQ-SCH-04 | isolated instance closes; main Chrome untouched (M3 acceptance) |
| 3.8 | Undo bar: 60 s window after every close; relaunches exactly what this action closed, in order; consumed after use | `src/schedule/UndoBar.swift` | REQ-SCH-09 | manual + unit test on relaunch list |
| 3.9 | Audit log: append-only JSONL, every firing with rail decisions + reasons; last-100 view in settings | `src/schedule/AuditLog.swift` | REQ-SCH-11 | unit test: log format + append-only |
| 3.10 | Menubar ▸ Focus session: upcoming fire-times, pause/resume, add rule (picker backed by AppCatalog) | `src/app/StatusBarController.swift`, `src/schedule/ScheduleEngine.swift` | REQ-SCH-13 | manual checklist |
| 3.11 | Schedule settings tab: rule list editor (live app picker), protected apps, activity view | `src/settings/SettingsWindow.swift` (placeholder until M4 full SwiftUI window) | REQ-SCH-13/11, REQ-SYS-02 | manual checklist |
| 3.12 | Seed reference rules (Slack 09:00 open / 18:00 close daily; Chrome Profile close weekdays 18:30) — **created disabled** | `src/schedule/RuleStore.swift` defaults | — | fresh install shows them disabled |
| 3.13 | Per-rule enable checkbox on the Schedule tab + save-merge fix: `Toggle(.checkbox)` per rule bound to `Rule.enabled`. `AppDelegate.onSave` now adopts the UI's rule snapshot instead of overwriting it with the store's copy (which had silently discarded every rule edit), via `Settings.mergedForSave(_:engineState:)` — user-owned fields from the UI, engine-mutated `ruleLastRunDay` + `schedulePaused` from the live store | `src/settings/SettingsRootView.swift`, `src/settings/Settings.swift`, `src/app/AppDelegate.swift` | REQ-SCH-16 | unit test (mergedForSave keeps a ticked rule + engine state) + offscreen render of the Schedule tab |

**Phase gate (M3 acceptance, roadmap.md):** 1-minute test rule + disposable
allowlisted app → graceful close at fire time → undo relaunches → typing defers
a close → audit log explains every decision → Chrome profile rule closes
exactly the isolated instance → picker lists an app installed after launch →
uninstalling a targeted app pauses its rule (`app-not-found`) instead of
failing. REQ-SCH-01..15 (meeting guard stubbed).

> **Gate status 2026-12-11: PASSED (live).** Seeded close-Calculator rule fired
> on the minute: all six rails audited in contractual order, graceful close,
> undo panel offered ("✅ Closed Calculator — ↩ undo" + live countdown),
> idempotence mark written (no re-fire on later ticks), audit log append-only
> and stable. Chrome mechanism A (isolated instances, `--user-data-dir`)
> validated live through the shipped code path by the module spike; mechanism
> B ships detection-only (beta). Typing-deferral + app-not-found pause +
> picker-rescan covered by unit suites (SafetyRails / ScheduleEngine /
> AppCatalog). Remaining manual item for the user: click ↩ Undo once on a
> real close to confirm relaunch on their machine.

---

## Phase 4 — M4: Meetings, chat & polish (~4–5 days)

Depends on: Phases 2 + 3.

| # | Task | Files | REQ | Verify |
|---|------|-------|-----|--------|
| 4.1 | Menu-bar exit & entrance animation: run-to-status-item → shrink-rise (~0.4 s) → icon pulse; entrance = gravity drop + squash reusing ThrowPhysics; focus-guard hides stay instant | `src/behavior/ExitAnimation.swift`, `src/app/StatusBarController.swift` (pulse hook), `src/physics/ThrowPhysics.swift` | REQ-MTG-03 | manual checklist; FSM states MenuBarExit/MenuBarEnter covered by test |
| 4.2 | Meeting detector: manual toggle (contract-grade), window-title patterns ("Huddle"/"Calling", editable per app), frontmost+pattern; camera/mic probing behind off-by-default exploratory toggle | `src/meeting/MeetingDetector.swift` | REQ-MTG-01 | simulated window (any app titled "Huddle — test") triggers hide; `app-not-found` no-op path logged |
| 4.3 | Meeting state: 60 s end-debounce, bubble queueing, wellness pause, rail-5 wiring (replaces M3 stub) | `src/meeting/MeetingState.swift`, `src/schedule/SafetyRails.swift` | REQ-MTG-01, REQ-SCH-08 | close rule defers during simulated meeting; fires after end+60 s |
| 4.4 | Chat provider registry: `ChatProvider` protocol (probe / send → ChatEvent stream / cancel), ProviderRegistry with per-provider namespaced session ids + fallback order; v1 registers providers 1–2 | `src/chat/ChatProvider.swift`, `src/chat/ProviderRegistry.swift` | REQ-CHAT-05/06 | unit test: fallback order → disabled; provider switch reroutes without restart |
| 4.5 | Provider 1: OpenAI-compatible SSE streaming adapter (vLLM default; same adapter serves LM Studio / Ollama / any OpenAI-shaped endpoint) | `src/chat/providers/OpenAICompatible.swift` | REQ-CHAT-01 | live: streams from `http://192.168.1.209:9000/v1` (qwen38) |
| 4.6 | Provider 2: Hermes CLI bridge — subprocess `hermes chat --oneshot --format stream-json`, NDJSON parser (system/init · text · result), `--resume <session_id>` multi-turn, optional `--safe-mode`; bridge live-verified on v0.23.6 | `src/chat/providers/HermesCLI.swift` | REQ-CHAT-04 | unit tests on NDJSON fixtures + `HermesCLIProviderTests.swift`; live: second bubble message recalls first message's context |
| 4.7 | Availability probing: per-provider `/v1/models` (2 s) + `hermes --version`; launch/wake/5-min cadence; per-provider status in settings | `src/chat/Availability.swift` | REQ-CHAT-02 | kill vLLM → badge hides; remove `hermes` from PATH → provider 2 silently disabled |
| 4.8 | Chat bubble UI: 💬 badge, input bubble, streaming text, active-provider label, thinking pose, Esc/click-away cancel, in-bubble "unavailable" note | `src/chat/ChatBubble.swift` | REQ-CHAT-01/05 | manual checklist both providers |
| 4.9 | Settings ▸ Chat tab: provider picker (ordered list + fallback), per-provider config (endpoint + Test button, model dropdown, safe-mode), "hide quietly when unavailable" | `src/settings/SettingsWindow.swift`, `src/settings/Settings.swift` | REQ-CHAT-05, REQ-SYS-02 | settings round-trip incl. provider choice |
| 4.10 | Full SwiftUI settings window (tabs: Schedule / Chat / Pet-Behavior / About), reset-to-defaults | `src/settings/SettingsWindow.swift` | REQ-SYS-02 | manual checklist |
| 4.11 | Second skin + skin switcher (atlas + animation table per skin) | `assets/sprites/`, `src/pet/PetSprite.swift` | REQ-PET-03 | switch at runtime, no restart |
| 4.12 | Launch at login (`SMAppService`) + single-instance enforcement | `src/app/AppDelegate.swift` | REQ-SYS-03 | second launch exits immediately; login item toggles |

**Phase gate (M4 acceptance, roadmap.md):** simulated Slack call → pet runs
into menu bar and disappears, bubbles queue, close rules defer; window closed →
pet drops back within 60 s. Provider 1 streams from vLLM; provider 2 continues a
conversation via `--resume`; provider switch in Settings reroutes without
restart; `hermes` absent → provider 2 disabled silently; chat
disabled → zero connections (`lsof -i -a -p $(pgrep shiibby)` empty). Settings
round-trip; login item works.

---

## Cross-cutting conventions (enforced in every phase)

- **Timing:** monotonic clock for behavior/animation; wall-clock only inside
  `ScheduleEngine` (with wake re-anchor + catch-up).
- **Privacy:** zero sockets except provider 1's user-configured endpoint.
  Verify with `lsof` at each phase gate. Provider 2 is a local subprocess.
  A future cloud provider (REQ-CHAT-07) is per-provider opt-in with
  Keychain-stored keys — never in settings.json.
- **Enforcement conservatism:** example rules ship disabled; `force` opt-in per
  rule; protection list always wins; every decision logged (rail 8).
- **Degradation:** missing Slack → no-op; missing/unreachable provider → that
  provider off (fallback to next in order, else chat hidden); never block the
  pet on any optional feature.
- **Extensibility:** new target apps need no code (AppCatalog); new actions/
  scopes are ActionRegistry entries; new chat providers are adapters + one
  registration; settings changes ship as schemaVersion migrations. An engine
  rewrite for any of these is a docs-review red flag.
- **New code placement:** follow the decision rules in
  [folder-structure.md](folder-structure.md) §"Where new code goes".

## Risks & mitigations

| Risk | Impact | Mitigation |
|------|--------|------------|
| Chrome profile isolation (mechanism A) doesn't survive real-world Chrome updates | REQ-SCH-04 broken | Spike 3.0 runs **before** building; mechanism-B window-sweep labeled beta as fallback; re-verify spike at each macOS upgrade |
| Slack not installed → meeting features untestable locally | M4 acceptance blocked | `MeetingDetector` built against a mockable signal interface; any app with a "Huddle" window works as test double; manual toggle is contract-grade |
| Bridge latency (~1.3 s per Hermes turn) feels laggy in bubble | Chat UX poor | Thinking pose from `system/init`; stream `text` chunks immediately; optional tokens/duration footer so latency feels deliberate |
| Focus guard false positives (pet hides too eagerly) | Annoying | Thresholds configurable in settings from M2; manual checklist item "pet returns within 3 s of stopping typing" |
| Single-module `swiftc` build grows unwieldy | Build friction | Allowed by design; revisit SwiftPM only if `tests/` outgrows the harness (conventions in scaffolding.md) |
| Ad-hoc signing → Gatekeeper rejection on copy | Distribution friction | Accepted for v1 (local use); documented in README; notarization explicitly out of scope |

## Definition of done — v1

- Every REQ-PET/BEH/SCH/MTG/CHAT/SYS ID implemented and verified per its phase gate
- `scripts/run.sh` works on a clean macOS 13+ Apple Silicon machine with only CLT installed
- RAM < 50 MB; zero network connections with chat disabled (lsof-verified)
- All four docs updated to match shipped behavior (docs-first rule held)
