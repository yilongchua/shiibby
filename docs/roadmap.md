# Shiibby Roadmap

## M0 — Design & scaffold ✅

- [x] `docs/`: scaffolding, folder-structure, wireframes, requirements, plan, roadmap
- [x] Design revision 1: schedule-based enforcement (rules, not sessions),
      minimal menubar (Focus session / Settings / Hide / Quit), Chrome-profile
      close scope, vLLM chat, Slack-meeting auto-hide — wireframes §5–§10
- [x] Design revision 2: menu-bar icon + run-to-menu-bar
      meeting exit/entrance animation (REQ-MTG-03, wireframes §9); chat as two
      backends — vLLM direct + Hermes CLI bridge with `--resume` multi-turn
      (REQ-CHAT-04/05, wireframes §10) — bridge live-verified 2026-12-10 on
      Hermes v0.23.6
- [x] Design revision 3 (2026-12-10): **dynamic extensibility** — schedule rules
      target any app via a live app catalog with `app-not-found` pause/resume
      (REQ-SCH-14), actions/scopes dispatch through registries and settings carry
      a schemaVersion with additive migrations (REQ-SCH-15); chat restructured
      as a swappable **provider registry** — v1 ships two local adapters
      (OpenAI-compatible, Hermes CLI), cloud adapters (ChatGPT/Claude) designed
      as opt-in Keychain-backed policy (REQ-CHAT-06/07) — wireframes §5, §10
- [ ] Review docs; adjust wireframes/requirements as needed

**Acceptance:** folder structure and REQ IDs agreed; no open design questions
blocking M1.

## M1 — MVP overlay pet

Deliverables:

- Transparent `NSPanel` overlay on the current screen
- Idle + walk-right/left + click-reaction behavior (subset of the FSM)
- 60 fps animation loop; first skin (procedural drawing or one sprite atlas)
- Menu-bar dropdown: exactly Focus session / Settings / Hide / Quit;
  status item uses the `house.fill` template icon (REQ-SYS-01)
- `scripts/build.sh` producing a runnable, signed `.app` (stable local identity when available)

**Acceptance:** `scripts/run.sh` launches shiibby; the pet walks along the
screen bottom; clicking triggers a reaction; quitting from the menubar works;
no Dock icon; house icon visible in the menu bar; RAM < 50 MB. REQ-PET-01/02,
REQ-BEH-01, REQ-SYS-01/04.

## M2 — Behavior & physics

Deliverables:

- Full FSM (cute / wave / jump / review / rest rolls)
- Petting detection (84 px / 1.25 s, 12 s cooldown)
- Drag + gravity drop + throw physics with squash
- Corner park → edge hide → hover-emerge cycle
- Focus guard (typing / fullscreen / media) — instant hide, no animation
- Wellness nudges (activity-gated, hourly)
- Manual meeting-mode toggle on pet right-click (REQ-BEH-07; instant hide for
  now — animated exit lands with detection in M4)

**Acceptance:** manual test checklist passes for every REQ-BEH-01..07; the pet
never steals focus; it hides while typing and returns after.

## M3 — Schedule enforcement

Deliverables:

- Rule model + `schemaVersion` migrations + JSON persistence (REQ-SCH-01/15)
- AppCatalog: live installed/running-app enumeration for the rule picker,
  bundleId resolution, `app-not-found` pause/resume per rule (REQ-SCH-14)
- ActionRegistry + ScopeResolver registries — engine dispatches by registry,
  no hardcoded action switch (REQ-SCH-15)
- Schedule engine: wall-clock tick, one-run-per-day idempotence, sleep
  catch-up window (REQ-SCH-12)
- Open action (NSWorkspace / `open -na` with args) (REQ-SCH-02)
- Close action: graceful terminate + grace + force opt-in (REQ-SCH-03)
- Chrome profile scope via isolated instances, mechanism-A detection in the
  rule editor (REQ-SCH-04)
- Full rail pipeline in order: allowlist → protection → dry-run → target
  check → meeting guard (stubbed until M4) → typing deferral → execute →
  undo bar → audit log (REQ-SCH-05..11)
- Menubar ▸ Focus session: upcoming fire-times, pause/resume, add rule
  (REQ-SCH-13); Schedule settings tab with rule list + activity view
- Reference rule set seeded as examples (Slack open 09:00 / close 18:00
  daily; Chrome P2 close weekdays 18:30) — created disabled by default

**Acceptance:** with a 1-minute test rule and a disposable app allowlisted →
app closes gracefully at fire time → undo relaunches it → deferral verified by
typing during the close moment → audit log explains every decision → Chrome
profile rule closes exactly the isolated instance, main Chrome untouched →
rule picker lists an app installed after launch without restart, and uninstalling
a targeted app pauses its rule with `app-not-found` instead of failing.
REQ-SCH-01..15 (meeting guard stubbed).

## M4 — Meetings, chat & polish

Deliverables:

- Meeting detection: title patterns + frontmost matching, 60 s end-debounce,
  bubble queueing, `app-not-found` no-op path (REQ-MTG-01/02); camera/mic
  probing behind an off-by-default toggle (exploratory)
- Menu-bar exit & entrance animation: run to status item → shrink-rise →
  icon pulse; entrance = gravity drop + squash reusing ThrowPhysics
  (REQ-MTG-03)
- Wire rail 5 (meeting guard) to real detection
- Chat provider registry: `ChatProvider` protocol, ProviderRegistry,
  per-provider namespaced session ids, picker + fallback order (REQ-CHAT-05/06)
- Provider 1 (OpenAI-compatible, vLLM default): badge + input bubble + SSE
  streaming + thinking pose + availability probing (REQ-CHAT-01/02)
- Provider 2 (Hermes CLI bridge): `hermes chat --oneshot --format stream-json`
  subprocess, NDJSON parsing (system/init · text · result), `--resume`
  multi-turn, optional `--safe-mode` (REQ-CHAT-04)
- Cloud adapters (OpenAI/ChatGPT, Anthropic/Claude) are NOT shipped in v1 —
  the REQ-CHAT-07 policy (opt-in, Keychain keys, "cloud" badge) is documented
  and the registry is the extension point
- Second skin + skin switcher; SwiftUI settings window (full REQ-SYS-02,
  including provider picker); launch at login + single instance (REQ-SYS-03)

**Acceptance:** simulated Slack call window (pattern match) → pet runs into the
menu bar and disappears, bubbles queue, close rules defer; window closed → pet
gravity-drops back within 60 s. With provider 1 enabled, the bubble streams
from `http://192.168.1.209:9000/v1` (qwen38); with provider 2 enabled, a second
message in the same bubble continues the conversation via `--resume` and the
agent retains earlier context; switching provider in Settings reroutes chat
without restarting the pet; with `hermes` absent from PATH, provider 2 is
silently disabled; with chat disabled entirely, zero network connections
(verified with `lsof`). Settings round-trip through JSON incl. schemaVersion
migration; login item toggles correctly.
