# Shiibby Requirements

Priorities map to roadmap milestones: **P1** = M1/M2 (the pet exists and behaves),
**P2** = M3 (schedule enforcement), **P3** = M4 (meeting detection, chat, polish).

## A. Pet presence & rendering

| ID | Pri | Requirement |
|---|---|---|
| REQ-PET-01 | P1 | shiibby renders as a transparent, borderless overlay window (one per screen). Floating level, never activates or steals focus, visible on all Spaces and alongside fullscreen apps. |
| REQ-PET-02 | P1 | 60 fps animation loop driven by a monotonic clock. Frames from a sprite atlas or procedural drawing. Supports horizontal flip and smooth scale transitions (1.0×–1.5×). |
| REQ-PET-03 | P3 | Skin system: ≥2 switchable skins; a skin = sprite atlas + animation table (row / frames / fps per behavior). |
| REQ-PET-04 | P2 | Home-screen selection: with multiple displays the pet's home screen is the **Built-in Display**; with a single display, that display. `NSScreen.main` must not be used for home selection (it follows the key window / menu bar and can land on an external display). Dragging re-anchors the pet to the screen its feet land on (§4 v0 slice). |

## B. Behavior

| ID | Pri | Requirement |
|---|---|---|
| REQ-BEH-01 | P1 | Behavior FSM with weighted random selection: idle (dominant ~77%), walk left/right along screen bottom (140–360 px targets, ~42 px/s), one-shot actions (cute / wave / jump / review). |
| REQ-BEH-02 | P2 | Interactions: single click → random cute action; double click → joke bubble; drag → pet follows cursor, release in air → gravity drop (~560 px/s²) with landing settle; fast release → throw with spin, wall bounce, and squash-on-land. |
| REQ-BEH-03 | P2 | Petting gesture: ≥84 px cumulative back-and-forth pointer motion within a 1.25 s window → "expectant" reaction; 12 s cooldown between pets. |
| REQ-BEH-04 | P2 | Corner behavior: parked at a bottom corner, after 5 min ignored shiibby retreats to the screen edge leaving a 24 px peek; hovering the peek triggers a ~0.8 s hop-back emergence. |
| REQ-BEH-05 | P2 | Focus guard: auto-hide when (a) a keydown occurred within the last 3 s, (b) a known media app is frontmost, (c) the frontmost app has a window ≥98% of screen size (fullscreen), or (d) meeting mode is active (REQ-MTG-01 — which uses the animated exit, REQ-MTG-03). Focus-guard hiding itself is instant, never animated. Re-show when conditions clear, unless manually hidden. |
| REQ-BEH-06 | P3 | Wellness nudges: hourly bubble (stretch + water) fired only if system input activity occurred within the last 5 min; suppressed during focus guard, meeting mode, drag, or when a bubble is already visible. |
| REQ-BEH-07 | P3 | Meeting mode (manual fallback): toggled from the pet right-click menu or settings; triggers the menu-bar exit animation (REQ-MTG-03) + bubble suppression until toggled off or auto-ended by REQ-MTG-01. |
| REQ-BEH-08 | P2 | Dock perch & jump-off (**revised 2026-12-11 — true-floor model**): the pet's floor is always the **true screen bottom** (`y = 0` = desktop surface) — there is no global Dock offset. The Dock is a single **mountable platform** spanning only the visible panel's x-range, read from the Dock process's Accessibility tree (its `AXList` child frame): `NSScreen.visibleFrame` and the Dock's CGWindowList bounds both report the full-screen container and must not be used for the span. Inside the span a grounded pet **auto-hops** onto the Dock top (straight-up launch; existing landing physics settle it with squash) and takes a constrained stroll there; outside the span it walks the desktop floor — **the pet never floats at Dock height over open desk** (the original bug: the Dock-top offset was applied across the full screen width while the Dock is a centered ~1106 pt panel). Walking or dropping off the Dock's edge falls to the true floor (existing platform-support rule). "Jump off" is unchanged — a physical leap (upward launch + sideways drift) that arcs and lands on whatever surface is beneath with a landing squash — triggered autonomously (~10% of walk completions), after 30–90 s of cumulative idle while perched (on the Dock platform or the floor; icon tops never accrue), and on demand via double-click. The idle fidget leap does not reset the ignored-timers (corner-park / edge-hide) — only real user interaction does. **Degradation:** Accessibility not granted, Dock hidden, side-docked, or panel unreadable → no Dock platform → floor-only (never floats). Z-order unchanged: pet panel = Dock + 1, bubbles/chat/undo bar = Dock + 2; the pet's transparent area stays click-through so Dock icons remain usable. |
| REQ-BEH-09 | P2 | Platform perching (e.g. desktop folder-icon tops): the pet treats arbitrary horizontal surfaces above the floor as perchable. Physics lands a falling body on the **highest** platform top it crosses while over its span (else the floor); the pet then stands, and takes a **constrained stroll** that stays within the platform's span instead of wandering off. If the surface beneath it disappears (platform removed / moved / the pet is nudged off), the pet drops under gravity to the next surface or the floor. Platform geometry is supplied as a pluggable `[Platform]` list in screen-local y-up space. **Position source (chosen 2026-12-11): opt-in Accessibility reader.** `DesktopIconReader` reads Finder desktop-icon frames through the Accessibility API, but only once the user has granted shiibby Accessibility in System Settings ▸ Privacy & Security ▸ Accessibility; shiibby **never prompts** (`AXIsProcessTrusted()` only, no prompt). When the permission is absent — or Finder is missing, or the read yields nothing — the icon-frame list is empty, so the feature stays inert and v0 (floor/Dock-only) behaviour is unchanged. A Behavior-tab toggle (**Perch on desktop icons**, default on) lets the user disable perching without revoking the OS permission — when off, the icon list is ignored and the AX poll stops. |
| REQ-BEH-10 | P2 | Keyboard control (opt-in, default on): arrow keys drive the pet — **← / →** walk left/right (short directional nudges that chain under OS key-repeat; key-up stops promptly), **↑** jumps (reuses the dock-jump leap in the facing direction). Routed via the app's global key monitor, so it needs the same Accessibility grant as REQ-BEH-09 and silently no-ops without it; arrow events are **not** fed to the typing/focus-guard signal, so driving the pet never hides it. Plain arrows are not consumed, so they still reach the focused app. A Behavior-tab toggle (**Arrow-key control**, default on) disables it. |
| REQ-BEH-11 | P2 | Double jump & combo movement (same Accessibility grant + Behavior-tab toggle as REQ-BEH-10): **↑ pressed again mid-air** adds one extra upward impulse — a double jump (max two jumps per airtime; horizontal velocity preserved, vertical launch reset). **← / → chained presses** build a movement combo: each press made within ~0.7 s of the previous one in the same direction triples that press's step *and* arrow-walk speed (1× → 3× → 9×, capped at 9× so the pet never teleports); the chain resets on a pause, a direction change, or landing. Arrow events still bypass the typing signal and are not consumed. |
| REQ-BEH-12 | P3 | Keep awake ("caffeinate", user directive 2026-12-11): a built-in, user-toggleable equivalent of `caffeinate -i -d` — while enabled, shiibby holds two IOKit power assertions (`PreventUserIdleSystemSleep` + `PreventUserIdleDisplaySleep`, named "shiibby keep-awake" so `pmset -g assertions` shows the source) and the Mac neither idle-sleeps nor sleeps its display. Native API only — zero subprocesses. Default **off** (power behaviour is never changed silently); toggle in Settings ▸ Behavior (the menu bar keeps its fixed four items); applied at launch and on every save, released at terminate. Verified on macOS 15: those are exactly the two assertions `caffeinate -i -d` creates; `PreventDisplaySleep` is rejected for user processes and must not be used. |

## C. Schedule enforcement (the differentiator)

Rules of the form *"<app> → <open|close> → <days> at <HH:MM>"*. See
wireframes.md §5–6 for the full model and rail pipeline.

| ID | Pri | Requirement |
|---|---|---|
| REQ-SCH-01 | P2 | Rule engine: user-created rules (app + open/close + days + time, local timezone); exactly one run per rule per calendar day (idempotence key = rule id + date); engine ticks every 30 s against wall clock. |
| REQ-SCH-02 | P2 | Open action: launch the app via `NSWorkspace` (or `open -na` with args for scoped Chrome instances). |
| REQ-SCH-03 | P2 | Close action: graceful quit only (`NSRunningApplication.terminate()`); force kill only when the rule opts in (`force: true`) and the app survives a 10 s grace period; blocked-by-dialog → defer, never kill. |
| REQ-SCH-04 | P2 | Chrome profile scope: close rules may target a specific Chrome profile via isolated instances (`--user-data-dir` per profile → separate process → terminate closes exactly that profile); rule editor shows which mechanism (A isolated / B window-sweep beta) a rule uses. |
| REQ-SCH-05 | P2 | Rail 1 — allowlist-only: shiibby acts only on apps present in a user-created rule; no implicit closing of any kind. |
| REQ-SCH-06 | P2 | Rail 2 — never-close protection list (defaults: Terminal, iTerm, Hermes processes, System Settings, Finder; user-editable); protects against close rules only. |
| REQ-SCH-07 | P2 | Rail 4 — typing deferral: close deferred while keydown <3 s ago (re-check every 2 s, cap = rule `maxDefer`, default 5 min, then proceeds after a 10 s warning bubble). Per-rule toggle, default on. Open rules never defer. |
| REQ-SCH-08 | P2 | Rail 5 — meeting guard: never close an app detected in an active meeting (REQ-MTG-01); defer until meeting ends + 60 s; detection unavailable → pass with log. Per-rule toggle, default on. |
| REQ-SCH-09 | P2 | Rail 6 — undo: 60 s undo bar after every close; undo relaunches exactly the apps this action closed, in order; consumed after use. |
| REQ-SCH-10 | P2 | Rail 7 — dry-run: global or per-rule; logs intended action without executing; visible "dry" badge on rule rows. |
| REQ-SCH-11 | P2 | Rail 8 — audit log: append-only JSONL at `~/Library/Application Support/shiibby/schedule-log.jsonl`; records every firing: timestamp, rule, intended action, each rail decision + reason, execution result, undo availability; last 100 viewable in settings. |
| REQ-SCH-12 | P2 | Sleep / missed runs: wall-clock scheduler; on wake, run if within catch-up window (default 10 min, "ran late" note), else skip with reason `missed-during-sleep`. |
| REQ-SCH-13 | P2 | Schedule controls in menubar ▸ Focus session: upcoming fire-times list, pause/resume schedule, add rule. |
| REQ-SCH-14 | P2 | Dynamic app catalog: the rule editor's app picker enumerates installed + running apps live (`NSWorkspace`) — any app is targetable the day it is installed, with no code change. Rules store the resolved `bundleId` + a `displayName` snapshot; at fire time the engine resolves the bundleId, and if the app is gone the rule pauses with state `app-not-found` (logged, same no-op contract as REQ-MTG-02) and auto-resumes when the app reappears. |
| REQ-SCH-15 | P2 | Future-proof schema & dispatch: `settings.json` carries a `schemaVersion`; RuleStore applies additive migrations on load (new fields ship with defaults; nothing is ever removed). Actions dispatch through an ActionHandler registry (v1: `open`, `close`; future: `minimize`, `quit-profile`, …) and scopes through a ScopeResolver registry (v1: `wholeApp`, `chromeProfile`; future scopes plug in identically) — new actions/scopes are registry entries, never engine rewrites. |
| REQ-SCH-16 | P2 | Per-rule enable checkbox: the Schedule tab lists each stored rule with a checkbox bound to `Rule.enabled`; ticking + Save enables that rule and the engine honours it from the next tick (no restart). Rules are created unticked (conservative default, REQ-SCH-01/12). Saving the settings window adopts the user-edited fields from the UI snapshot (rules incl. the enable flags, chat, behavior, catch-up, protection list) while preserving engine-mutated state (`ruleLastRunDay` idempotence marks, `schedulePaused`) — `Settings.mergedForSave(_:engineState:)`. |

## D. Meeting detection & auto-hide

| ID | Pri | Requirement |
|---|---|---|
| REQ-MTG-01 | P3 | Detect active meetings (Slack first): signal sources in priority order — manual toggle (guaranteed), window-title patterns (defaults "Huddle"/"Calling", user-editable per app), frontmost-app + pattern match, optional camera/mic probing (exploratory, off by default). On detect: pet plays the menu-bar exit animation (REQ-MTG-03) then is hidden, bubbles suppressed + queued, wellness timers paused, rail 5 armed. On clear for 60 s: entrance animation, restore. |
| REQ-MTG-02 | P3 | Clean no-op when the target app is not installed (e.g. Slack absent): rules referencing it log `app-not-found`; detection module idles. |
| REQ-MTG-03 | P3 | Menu-bar exit & entrance animation: on meeting start or manual hide, the pet runs along the screen bottom to the status item, shrinks and rises into the menu bar (~0.4 s, scale 1.0→0.2 + fade; total ~1.5–2.5 s), and the status item pulses once. On restore: the status item pulses, the pet appears at the top edge in a falling/lifted pose and gravity-drops back with a landing squash (~1 s, reusing ThrowPhysics), settling to idle. |

## E. Chat (optional — swappable provider registry)

| ID | Pri | Requirement |
|---|---|---|
| REQ-CHAT-01 | P3 | Provider 1 — OpenAI-compatible (default): chat against a user-configured OpenAI-shaped endpoint (default `http://192.168.1.209:9000/v1`, verified live; models listed via `/v1/models`). The same adapter covers LM Studio, Ollama, and any future OpenAI-shaped local server. 💬 badge on the pet when reachable; input bubble with SSE-streamed responses; "thinking" pose while streaming; Esc/click-away cancels. |
| REQ-CHAT-02 | P3 | Availability probing: per provider — OpenAI-compatible `GET /v1/models` (2 s timeout); Hermes `hermes --version` exits 0 (cheap; no model call). Probed at launch, on wake, and every 5 min while chat is enabled. Unavailable → badge hidden, that provider silently skipped, pet fully functional; per-provider status shown in Settings ▸ Chat. |
| REQ-CHAT-03 | P3 | Privacy: local-first. Endpoints/config stored locally only; chat history and session ids in-memory only, namespaced per provider; chat off by default. Cloud providers (REQ-CHAT-07) are the only exception and are explicit opt-in. |
| REQ-CHAT-04 | P3 | Provider 2 — Hermes CLI bridge ("CLI-like chat"): per message, spawn `hermes chat -q "<message>" --oneshot --format stream-json`, appending `--resume <session_id>` on subsequent turns to continue the conversation; optional `--safe-mode` toggle. Parse NDJSON events: `system/init` → thinking pose; `text` → streamed chunks appended to the bubble; `result` → capture `session_id` (+ optional tokens · duration footer). Live-verified 2026-12-10 on v0.23.6: multi-turn via `--resume` keeps context across separate processes. Never bundles or requires Hermes. |
| REQ-CHAT-05 | P3 | Provider selection & fallback: picker in Settings ▸ Chat; on launch the active provider is used if it probes available; if it becomes unavailable mid-use, fall back along the user-ordered provider list, else show an in-bubble "unavailable" note and hide the badge — never block the pet. |
| REQ-CHAT-06 | P3 | Provider registry: all chat flows through one `ChatProvider` protocol (id, kind local/cloud, `probe()`, `send() → ChatEvent stream {thinking, chunk, done(sessionId), error}`, `cancel()`) behind a ProviderRegistry. Adding a provider = one adapter file + registration; switching providers never restarts the pet; session ids are namespaced per provider. v1 ships providers 1–2; the registry is the extension point for future switches (ChatGPT, Claude, …). |
| REQ-CHAT-07 | P3 | Cloud provider policy (designed, NOT shipped in v1): cloud adapters (e.g. OpenAI/ChatGPT API, Anthropic/Claude API) are explicit per-provider opt-in; API keys live in macOS Keychain (never settings.json); provider rows carry a persistent "cloud" badge and a per-provider network note; disabling a provider stops all its traffic. Cursor is not viable as a provider (no public chat API) — recorded so the expectation is set; if Cursor ever exposes an API or CLI it registers as a normal adapter. |

## F. System & settings

| ID | Pri | Requirement |
|---|---|---|
| REQ-SYS-01 | P1 | Menu-bar app (`LSUIElement`): no Dock icon; status item shows the `dog.fill` SF Symbol (template-rendered, adapts to light/dark menu bar; pulses on menu-bar exit/entrance) with a dropdown of exactly four top-level items — Focus session (upcoming rules + pause/resume + add rule), Settings… (⌘,), Hide shiibby (⌘H), Quit shiibby (⌘Q). Rich interaction lives on the pet (REQ-BEH-02). |
| REQ-SYS-02 | P2 | Settings persisted as JSON at `~/Library/Application Support/shiibby/settings.json` with a `schemaVersion` (additive migrations on load); rules + protected apps + chat provider config (active provider, per-provider settings, safe-mode) in the same store; sane defaults; reset-to-defaults action. |
| REQ-SYS-03 | P3 | Launch at login (`SMAppService`); single-instance enforcement. |
| REQ-SYS-04 | P1 | Builds with `swiftc` + Command Line Tools on macOS 13+. No Xcode project, no third-party dependencies. |
| REQ-SYS-05 | P2 | Privacy: zero network calls except the optional chat — local providers make no cloud calls; a cloud provider (if ever enabled, REQ-CHAT-07) is per-provider opt-in with Keychain-stored keys; no telemetry; no data leaves the machine without an explicitly enabled provider. |

## G. Non-goals (v1)

- Windows / Linux support
- Live2D or 3D models
- Shipping cloud chat adapters in v1 — the registry and policy exist (REQ-CHAT-06/07) but v1 ships local providers only
- Multi-user profiles
- Sound effects beyond optional minimal UI blips
- Per-app meeting detection beyond title patterns (camera/mic probing is exploratory only)
- Shipping or bundling Hermes — the bridge uses whatever Hermes CLI is installed on the user's machine, and degrades to another provider or disabled when absent
