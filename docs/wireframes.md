# Shiibby Wireframes

ASCII + mermaid wireframes for the design. Coordinates are points (pt) on a
97×105 base pet; everything scales with the user's size setting.

---

## 1. Desktop presence

```
Desktop (full screen)
┌──────────────────────────────────────────────────────────────────────┐
│ menubar:  ……  🔋 📶   [🐶]  ← shiibby status item (dog icon)         │
├──────────────────────────────────────────────────────────────────────┤
│                                                                      │
│                      ┌────────────────────────────┐                  │
│                      │ bubble (236×78)            │ ← rule notices,  │
│                      │ "Closing Slack in 10 s"    │   chat, nudges   │
│                      └─────────────┬──────────────┘                  │
│                                    │ tail (points at pet)            │
│                            ┌───────┴───────┐                         │
│                            │               │                         │
│                            │   🐶 shiibby  │  ← pet overlay          │
│                            │  ~97×105 pt   │    transparent NSPanel  │
│                            └───────────────┘    floating level,      │
│                                                  never steals focus  │
│ ══════════════════════════════════════════════════                   │
│ Dock                                                                 │
└──────────────────────────────────────────────────────────────────────┘
```

Window properties (all pet + bubble windows):

- `NSPanel`, borderless, `nonactivatingPanel` — clicks never change the frontmost app
- level: Dock + 1 (above the Dock's band so a perched pet's feet stay visible —
  REQ-BEH-08; below the menu bar)
- `canJoinAllSpaces` + `fullScreenAuxiliary` — visible on every Space, next to fullscreen apps
- transparent background, no shadow on pet window; shadow on bubble only
- pet window: mouse events ON; bubble window: `ignoresMouseEvents = YES`

## 2. Pet interaction hitboxes

The menubar stays minimal (§7); rich interaction lives on the pet itself:

```
Pet overlay (front view, ~97×105 pt)
┌─────────────────────────────────┐
│                                 │
│   LEFT-CLICK                    │ → random cute action (head-tilt / roll / expectant)
│   DOUBLE-CLICK                  │ → joke bubble (offline joke pool, ~8 s)
│   DRAG (press + move)           │ → pet follows cursor; lifted pose while dragging
│   RELEASE IN AIR                │ → gravity drop (~560 px/s²), landing settle
│   FAST RELEASE (throw)          │ → spin + wall bounce + squash-on-land
│   HOVER-PET                     │ → ≥84 px back-and-forth motion within 1.25 s
│     (sweep mouse over pet)      │    → "expectant" reaction, 12 s cooldown
│   RIGHT-CLICK                   │ → context menu: [Meeting mode] [Quit shiibby]
│                                 │
└─────────────────────────────────┘
```

## 3. Behavior FSM

```mermaid
stateDiagram-v2
    [*] --> Startup
    Startup --> Idle
    Idle --> Walk: walk roll (~12%)
    Idle --> Cute: ~7%
    Idle --> Wave: ~2%
    Idle --> Jump: ~1%
    Idle --> Review: ~1%
    Walk --> Idle: reached target, rest roll
    Walk --> CornerPark: parked at bottom corner
    Cute --> Idle
    Wave --> Idle
    Jump --> Idle
    Review --> Idle
    CornerPark --> EdgeHide: ignored for 5 min
    EdgeHide --> EdgeEmerge: hover on 24 px peek
    EdgeEmerge --> Idle: hop back (~0.8 s)
    Idle --> FocusHidden: typing / fullscreen / media
    FocusHidden --> Idle: conditions clear
    Idle --> MenuBarExit: meeting start / manual hide
    MenuBarExit --> Hidden: ran into the menu bar (§9 animation)
    Hidden --> MenuBarEnter: meeting end / Show shiibby
    MenuBarEnter --> Idle: dropped back onto the desktop
    state "Any state" as Any
    Any --> Dragged: user drag
    Dragged --> Falling: released in air
    Falling --> CornerPark: landed at corner
    Falling --> Idle: landed mid-screen
```

Weights are per-decision rolls after each behavior ends (rest roll: 88% idle,
7% cute, 4% wave, 1% review by default; adjustable in Settings ▸ Actions). Walk targets 140–360 px at ~42 px/s.

### Dock perch & jump-off (REQ-BEH-08, revised 2026-12-11)

The pet's floor is the **true screen bottom** (`fsm.y = 0` = desktop surface)
on every display — there is no global Dock offset. The Dock is one **mountable
platform**: `DockPanelReader` reads the Dock process's `AXList` frame through
Accessibility (the only source that reports the visible panel — `visibleFrame`
and the Dock's CGWindow bounds are both the full-screen container), and the
controller turns it into `Platform(minX, maxX, topY: dockInset, mountable: true)`
for the screen the panel lives on. A grounded pet that enters the span
**auto-hops** onto the Dock top (`applyAutoMount`: straight-up launch sized to
clear the top + 24 px; the existing landing physics settle it with a squash); a
pet walking off the edge drops to the floor (`applyPlatformSupport`). Outside
the span the pet walks the desktop floor — it never floats at Dock height over
open desk. No Accessibility grant, hidden Dock, side-docked Dock, or unreadable
panel → no platform → floor-only.

*Jump off the dock* reuses the airborne physics: `beginDockJump()` launches the
body upward (~380 px/s → ~130 px apex) with a random sideways drift
(70–160 px/s), and gravity carries it back down onto whatever surface is
beneath (Dock top or desktop floor) with the usual landing squash + settle. It
fires autonomously on ~10% of walk completions, on demand from a double-click,
and — as a boredom fidget — after 30–90 s of cumulative idle while perched (on
the Dock platform or the floor; icon tops never accrue). A `dockJumpWait` timer
accrues only while the pet is grounded + idle on the floor (y ≈ 0) or a
mountable platform; it pauses during walks and hidden states, re-rolls after
every leap, and is reset by user interaction.
The fidget leap passes `resetsIgnoredTimers: false`, so it never starves the
corner-park / edge-hide ignore chain — only real interaction resets those.

Z-order: the Dock's own window sits at level 20, so the pet panel renders at
Dock + 1 — otherwise the Dock band paints over the paws and the pet looks
clipped even with a correct floor. Bubbles, the chat panel and the undo bar
render at Dock + 2 (above the pet, below the menu bar at 24). The pet window
stays click-through outside the dog rect (`PetView.hitTest` returns nil), so
Dock icons underneath remain usable.

## 4. Multi-screen roaming

```
Main display                        Secondary display
┌──────────────────────┐            ┌──────────────────────┐
│                      │            │                      │
│          🐶 ─────────┼────────────┼──→                    │
│  window A draws pet  │            │  window B draws same │
│  at (x − offsetA)    │            │  pet at (x − offsetB)│
│                      │            │                      │
└──────────────────────┘            └──────────────────────┘

One NSWindow per screen. Shared PetState (position/velocity/animation).
Each window's Canvas clips to its screen rect and translates by
screenOffset, so a single roaming pet appears seamless across monitors.
```

**Home-screen rule (REQ-PET-04, user directive 2026-12-11):** at launch the
pet homes on the **Built-in Display** when multiple displays are present;
with a single display, that display. Never `NSScreen.main` (it follows the
key window / menu bar). Full per-screen roaming above is the end state; the
v0 slice ships home selection + **drag re-anchoring** — dropping/throwing the
pet onto another screen moves its coordinate frame to that screen and it
stays there (walks, corner-parks, and edge-hides on the new screen).

## 5. Schedule enforcement (the core feature)

Enforcement is **rule-based scheduling**, not focus sessions. The user creates
rules of the form: *"<app> → <open|close> → <days> at <HH:MM>"*.

### Rule model

```
Rule {
  id:        UUID
  app:       bundle id or app name        (e.g. com.tinyspeck.slackmacgap)
  action:    open | close
  days:      subset of {Mon..Sun}         (or daily / weekdays shortcuts)
  time:      HH:mm (local timezone)
  scope:     wholeApp | chromeProfile(name)   ← close action only, Chrome rules
  enabled:   bool
  force:     bool (allow kill after grace period — close rules only, default false)
  maxDefer:  seconds (typing-deferral cap, default 300)
}
```

### Dynamic targeting & dispatch (design revision 3)

- **Apps are data, not code.** The rule editor's app picker enumerates
  installed + running apps live (`NSWorkspace` via AppCatalog), so any app
  is targetable the day it is installed. Rules store the resolved bundleId
  + a displayName snapshot; at fire time the engine re-resolves — app gone
  → rule pauses `app-not-found` (logged; same no-op contract as REQ-MTG-02)
  and auto-resumes when the app reappears.
- **Actions & scopes dispatch through registries.** `action: open|close`
  resolves via the ActionHandler registry; `scope` via the ScopeResolver
  registry (v1: `wholeApp`, `chromeProfile`). Future actions (`minimize`,
  `quit-profile`, …) and scopes register — the engine never grows a switch.
- **Settings evolve via schemaVersion.** `settings.json` carries a
  `schemaVersion`; new rule fields ship with defaults through additive
  migrations. Nothing is ever removed. (REQ-SCH-14/15)

### Reference rule set (the scenario this ships with)

```
R1  Slack   open   daily        09:00
R2  Slack   close  daily        18:00
R3  Chrome close  weekdays     18:30   profile: "Profile 2"
```

### Rule lifecycle

```
                    ┌─────────────────────────────────────────┐
                    │              SCHEDULE ENGINE            │
                    │  (wall clock, local timezone)           │
                    └─────────────────────────────────────────┘
 every 30 s check:  for each enabled rule:
                    is now ≥ rule.time today and not yet run today?
                            │ yes
                            ▼
                    ┌───────────────┐
                    │  SAFETY RAILS │  ← §6 evaluation pipeline
                    │  (defer /     │
                    │   skip / pass)│
                    └───────┬───────┘
                     pass   │        defer → re-evaluate every 2 s
                            ▼              (until pass or maxDefer)
                    ┌───────────────────────────────────────────────┐
                    │    EXECUTE                                    │
                    │ open:  NSWorkspace launch / open -na …        │
                    │ close: graceful terminate (§6 rail 3)         │
                    └───────┬───────────────────────────────────────┘
                            ▼
                    ┌───────────────┐
                    │  UNDO BAR     │  ← close rules only, 60 s (§6 rail 6)
                    └───────┬───────┘
                            ▼
                    ┌───────────────┐
                    │   AUDIT LOG   │  ← every intended/executed/deferred/
                    │  (JSON, local)│    skipped action + reason (§6 rail 8)
                    └───────────────┘
```

### Rule notices (bubble, above pet)

```
[OPEN FIRES]                          [CLOSE ARMED]
┌──────────────────────────────┐      ┌──────────────────────────────┐
│ 🐶 Opening Slack (rule R1)   │      │ ⏳ Closing Slack in 10 s     │
│                              │      │    (rule R2)  [Cancel]      │
└──────────────────────────────┘      └──────────────────────────────┘

[CLOSE DEFERRED — typing]             [CLOSE SKIPPED — protected]
┌──────────────────────────────┐      ┌──────────────────────────────┐
│ ⌨️ You're typing — holding   │      │ 🛡️ Terminal is protected;    │
│    Slack close (R2)          │      │    rule skipped (logged)     │
└──────────────────────────────┘      └──────────────────────────────┘

[CLOSE DONE — undo window]
┌──────────────────────────────┐
│ ✅ Closed Slack, Chrome P2   │
│ ↩ undo (0:58)               │
└──────────────────────────────┘
```

### Sleep / missed-run policy

The scheduler is wall-clock based (the one exception to the monotonic-clock
convention — schedules need real time). On wake from sleep:

- If a rule's time passed while asleep and now − rule.time ≤ catch-up window
  (default 10 min): run it immediately, bubble note "ran late (was asleep)".
- Else: mark skipped for today, log reason `missed-during-sleep`.
- Exactly one run per rule per calendar day (idempotence key = rule.id + date).

### Chrome profile close — mechanism options

Chrome runs as ONE browser process; profiles are windows inside it. Chrome's
AppleScript dictionary exposes no per-profile window property, so:

```
MECHANISM A — isolated instances (recommended, reliable)
  shiibby launches the managed profile as its own Chrome instance:
    open -na "Google Chrome" --args \
      --user-data-dir="$HOME/Library/Application Support/shiibby/chrome/<profile>" \
      --profile-directory="<profile>"
  → separate process → graceful terminate() closes exactly that profile.
  Cost: first-run logins per managed profile (no sync with main Chrome).
  The rule editor shows which mechanism a rule uses.

MECHANISM B — window sweep (best-effort, no isolation)
  For normally-launched Chrome: enumerate windows (AppleScript /
  CGWindowListCopyWindowInfo) and close those matching user-configured
  title/URL patterns for the profile. Unreliable — window titles don't
  carry profile identity; presented as "beta" in the rule editor.
```

shiibby detects at rule-creation time which mechanism is usable and says so.
(Machine check 2026-12-10: Chrome 158 installed, profiles Default + Profile
1–6, 9 on disk — mechanism A fits the existing profile layout.)

## 6. Enforcement safety rails (full explanation)

Eight rails, evaluated as a pipeline in the order shown in §5. Every rail can
**pass**, **defer** (re-check every 2 s until pass or the rule's `maxDefer`
is reached), or **skip** (terminal decision, logged). Every decision lands in
the audit log (rail 8).

### Rail 1 — Allowlist-only

- **What:** shiibby can only ever act on apps that appear in a user-created
  rule. There is no implicit closing, no "cleanup", no app-discovery-driven
  action of any kind.
- **Why:** the pet must never touch an app the user hasn't explicitly
  scheduled. This is the trust boundary of the whole feature.
- **Edge cases:** app deleted/renamed → rule logs `app-not-found`, skipped.
  Bundle id changes after an app update → re-resolve by name; log if ambiguous.

### Rail 2 — Never-close protection list

- **What:** a list of apps that close rules can never touch, regardless of
  schedule. Ships with defaults (Terminal, iTerm, Hermes-related processes,
  System Settings, Finder); user adds/removes entries in settings.
- **Why:** protects the user's shell/agent sessions and anything they pin.
- **Behavior:** a close rule targeting a protected app is skipped with reason
  `protected`. Open rules are unaffected (opening a protected app is harmless).
- **Precedence:** protection beats every other rail except undo relaunch
  (undo only relaunches apps shiibby itself closed, so no conflict).

### Rail 3 — Graceful-first close

- **What:** closing means `NSRunningApplication.terminate()` — a polite quit
  request; the app can save documents, show "unsaved changes" dialogs, or
  refuse. Force kill (`forceTerminate`) happens ONLY if the rule sets
  `force: true` AND the app is still alive after the grace period
  (default 10 s).
- **Why:** an 18:00 Slack close should never risk losing work; an app with
  unsaved changes gets its chance to ask.
- **Edge cases:** app shows a save dialog → terminate() waits on it; if the
  dialog blocks past grace and `force` is false, the close is deferred
  (never killed) and logged `blocked-by-dialog`. Chrome isolated instances
  (§5 mechanism A) terminate cleanly per profile.

### Rail 4 — Typing deferral

- **What:** if a keydown occurred within the last 3 s
  (`CGEventSourceSecondsSinceLastEventType`), the close is deferred: re-check
  every 2 s, up to the rule's `maxDefer` (default 5 min). Bubble notice
  "holding close — you're typing". After maxDefer the close proceeds anyway
  (the schedule wins eventually; infinite deferral would silently break the
  user's routine).
- **Why:** don't yank an app out from under someone actively working in it.
- **Config:** per-rule `deferWhileTyping` toggle (default on). Open rules
  never defer.
- **Edge cases:** continuous typing keeps deferring up to maxDefer, then
  proceeds after a 10 s warning bubble first.

### Rail 5 — Meeting guard

- **What:** never close an app detected to be in an active meeting or call.
  Primary signal: the app is frontmost AND a call-pattern window is detected
  (§9). Deferred until the meeting ends + 60 s grace.
- **Why:** closing Slack mid-huddle because a rule fired at 18:00 would be
  maddening; a live meeting outranks the user's own schedule.
- **Config:** per-rule `respectMeetings` (default on). If meeting detection is
  unavailable (app not installed / signal source disabled), the rail passes
  and logs `meeting-check-unavailable`.
- **Edge cases:** detection false-negative → the rule closes on schedule
  (documented limitation; the undo bar still covers it).

### Rail 6 — Undo window

- **What:** after any close executes, a 60 s undo bar appears (bubble). Undo
  relaunches exactly the apps this action closed, in order, via
  `NSWorkspace.open` / the isolated-instance launch command for Chrome
  profiles. After 60 s the bar dismisses itself; the action stays logged.
- **Why:** every automatic close is one tap away from being undone. This is
  what makes automated app-closing trustworthy.
- **Edge cases:** undo of a Chrome profile close re-launches the isolated
  instance (§5 mechanism A). If the app was already re-opened manually, undo
  is a no-op and logs `already-running`.

### Rail 7 — Dry-run mode

- **What:** global or per-rule toggle. In dry-run, the engine evaluates rails
  and logs the *intended* action (`would-close Slack at 18:00`) without
  executing anything.
- **Why:** new rules can be validated against a full day of real scheduling
  before they're allowed to touch apps.
- **UI:** rule rows show a "dry" badge; a banner appears in settings while any
  rule is in dry-run.

### Rail 8 — Audit log

- **What:** JSON log at
  `~/Library/Application Support/shiibby/schedule-log.jsonl`, appended to and
  rotated at 1 MB (two archives kept). Every rule
  firing records: timestamp, rule id, intended action, each rail decision
  (pass/defer/skip + reason), execution result, undo availability.
- **Why:** automatic app-closing must be explainable after the fact. "Why did
  Chrome close at 18:31?" always has a logged answer.
- **UI:** settings ▸ Schedule ▸ Activity shows the last 100 entries; the raw
  file is user-accessible.

### Rail pipeline order (summary)

```
rule fires
  → 1 allowlist check       (pass or skip: app-not-in-rules — impossible by construction)
  → 2 protection list       (skip: protected)
  → 7 dry-run?              (log intent only, stop)
  → target exists/running?  (skip: not-running for close, already-open for open)
  → 5 meeting guard         (defer until meeting ends + 60 s)
  → 4 typing deferral       (defer while typing, cap maxDefer)
  → 3 execute graceful close (force only if rule.force and grace expired)
  → 6 undo bar              (close rules)
  → 8 audit log             (always)
```

## 7. Menu bar dropdown (minimal — as specified)

Exactly four top-level items:

```
🐶 shiibby
──────────────────────────
▸ Focus session
    Next: Slack close — today 18:00
    Next: Chrome P2 close — Fri 18:30
    ─────────────────────
    Pause schedule…      (shows "Resume schedule…" when paused)
    Add rule…
──────────────────────────
Settings…                ⌘,
Hide shiibby             ⌘H
Quit shiibby             ⌘Q
```

The Focus session submenu lists upcoming rule fire-times and schedule
controls. Everything else lives on the pet (§2) or in Settings (§8).

## 8. Settings panel (SwiftUI window, tabbed)

```
┌─ shiibby Settings ──────────────────────────────────────────────┐
│ [Pet] [Behavior] [Schedule] [Chat] [About]                      │
│                                                                 │
│ ── SCHEDULE tab ──                                              │
│ Rules                                    [+ Add rule…]          │
│ ┌────────────────────────────────────────────────────────────┐  │
│ │ R1  Slack    open   daily      09:00          [edit] [⏸]  │  │
│ │ R2  Slack    close  daily      18:00          [edit] [⏸]  │  │
│ │ R3  Chrome   close  Mon–Fri    18:30  P2     [edit] [⏸]  │  │
│ │     └ mechanism A (isolated instance) · dry-run: off      │  │
│ └────────────────────────────────────────────────────────────┘  │
│ Protected apps: [Terminal] [Hermes] [+] …                       │
│ Activity (audit log) …        Catch-up window: [10] min         │
│                                                                 │
│ ── CHAT tab ──                                                  │
│   [x] Enable chat                                               │
│   Provider: [vLLM (local) ▾]   fallback order: vLLM → Hermes → off │
│   ── vLLM (OpenAI-compatible) ──                                │
│   Endpoint: [http://192.168.1.209:9000/v1        ]  [Test]      │
│   Status:   ● available — models: qwen38, qwen4-35b-nvfp4,      │
│             coding-default                                      │
│   Model:    [qwen38 ▾]                                          │
│   ── Hermes (CLI bridge) ──                                     │
│   Status:   ● hermes v0.23.6 found                              │
│   [ ] safe-mode conversations (agent runs with reduced tools)   │
│   (future, opt-in: ☁ OpenAI/ChatGPT · ☁ Anthropic/Claude —      │
│    "cloud" badge + Keychain keys; policy REQ-CHAT-07, not v1)   │
│   When unavailable: [x] hide chat quietly (pet keeps working)   │
│                                                                 │
│ ── PET / BEHAVIOR tabs ──                                       │
│   Skin, size, walks, nudges, focus-guard thresholds,            │
│   joke toggle, meeting-detection source toggles (§9)            │
│                                                                 │
│                                  [Reset defaults] [Save]        │
└─────────────────────────────────────────────────────────────────┘
```

## 9. Meeting detection & auto-hide (Slack)

When a meeting/call is detected, shiibby runs into the menu bar and disappears
(§9 animation below), suppressing all bubbles until the meeting ends (60 s
debounce on the "ended" signal), then drops back onto the desktop.

```
SIGNAL SOURCES (priority order)
┌────────────────────────────────────────────────────────────────┐
│ 1. Manual         user toggles "meeting mode" (pet right-click │
│                   menu or settings) — guaranteed fallback      │
│ 2. Window titles  Slack windows matching call patterns         │
│                   (defaults: "Huddle", "Calling"; user-editable │
│                   pattern list per app)                        │
│ 3. Frontmost+call target app frontmost AND a pattern match     │
│                   → meeting active (reduces false positives)   │
│ 4. Camera/mic     EXPLORATORY (M4): IOKit camera power-state / │
│                   privacy-indicator probing. Unproven — behind │
│                   a settings toggle, off by default.           │
└────────────────────────────────────────────────────────────────┘

DETECT ──▶ MEETING MODE
            • pet plays the menu-bar exit animation (§ below), then hides
              (window orderOut, state kept — not destroyed)
            • suppress jokes / wellness / rule-notice bubbles
              (rule notices queue and show after the meeting)
            • pause wellness timers
            • rail 5 (meeting guard) arms for close rules
END (signal clear for 60 s) ──▶ entrance animation, then queued bubbles
```

### Menu-bar exit & entrance animation

Exit — fires on meeting start AND on manual Hide (⌘H):

```
  1. pet switches to run pose (walk frame set at 1.5× speed)
  2. runs horizontally along the screen bottom toward the status
     item's current x (read live from the NSStatusBar button's
     window frame — it moves if other items appear/disappear)
  3. on arrival: quick shrink-and-rise toward the menu bar (~0.4 s,
     scale 1.0 → 0.2, y climbs to the screen top, fading out)
  4. status item pulses once on arrival (~0.25 s scale bounce)
  total ~1.5–2.5 s depending on distance; pet state kept as Hidden
```

Entrance — fires on meeting end AND on Show:

```
  1. status item pulses once
  2. pet appears at the top edge under the status item in the
     falling/lifted pose
  3. drops with gravity (~560 px/s²), lands with squash
     (reuses ThrowPhysics), settles into Idle
  total ~1 s
```

Focus-guard auto-hide (typing / fullscreen / media) stays INSTANT —
orderOut with no animation. A pet sprinting across the screen while
the user types would be distracting; the animation is reserved for
deliberate transitions (meeting mode, manual Hide/Show).

Availability notes (probed on this machine, 2026-12-10):

- Slack is **not currently installed** → the module must no-op cleanly; rules
  referencing Slack log `app-not-found` instead of failing.
- Detection is heuristic by nature; the manual toggle is the contract-grade
  fallback, and rail 5 treats "detection unavailable" as pass-with-log.

## 10. Chat bubble (swappable provider registry)

All chat flows through one `ChatProvider` protocol behind a
ProviderRegistry: `{id, kind local/cloud, probe(), send() → ChatEvent
stream, cancel()}`. v1 ships two LOCAL providers (below); switching
providers is a settings change — no restart, and session ids are
namespaced per provider. Adding a provider = one adapter file + one
registration line. Cloud providers (ChatGPT, Claude) are designed but
NOT shipped in v1: per-provider opt-in, Keychain-stored keys, persistent
"cloud" badge (REQ-CHAT-06/07). Cursor is not viable as a provider — no
public chat API; if one ever appears it registers like any adapter.

```
[CHAT ENABLED + ENDPOINT REACHABLE]
  A small 💬 badge fades in near the pet's head.
  Click badge → input bubble appears above pet:

      ┌────────────────────────────────────┐
      │ 💬 ask shiibby…                [➤] │
      └────────────────────────────────────┘

  User types → bubble switches to streaming response:

      ┌────────────────────────────────────┐
      │ 🐶 qwen38: Your 18:00 Slack rule   │
      │ will close Slack — want me to add  │
      │ a meeting guard?  ▍                │
      └────────────────────────────────────┘
      (SSE stream from /v1/chat/completions; pet plays "thinking"
       pose while streaming; Esc or click-away cancels)

[ENDPOINT UNREACHABLE]
  Badge never appears; chat silently disabled; pet fully functional.
  Availability probe: GET /v1/models (2 s timeout) at launch, on wake,
  and every 5 min while chat is enabled. Status shown in Settings.

PROVIDER 2 — HERMES CLI BRIDGE ("CLI chat" in a bubble)
  Selected in Settings ▸ Chat; same badge + bubble UI, replies come
  from the local Hermes agent instead of a raw model:

    hermes chat -q "<message>" --oneshot --format stream-json \
        [--resume <session_id>]

  NDJSON events → bubble mapping (verified live 2026-12-10, v0.23.6):
    {"type":"system","subtype":"init"}  → thinking pose, "…" cursor
    {"type":"text","text":"…"}          → append chunk, stream into bubble
    {"type":"result","session_id":…}    → keep session_id; next message
                                          passes --resume → real multi-turn
                                          CLI chat; optional footer with
                                          tokens · duration

  Probe: `hermes --version` exits 0 (cheap; no model call).
  NOTE: the bridge is a full agent (tools, memory, skills) — not just a
  model. Settings expose an optional per-conversation --safe-mode.

[PRIVACY]
  Provider 1 endpoint is user-configured (default: local-network vLLM at
  http://192.168.1.209:9000/v1 — verified live 2026-12-10, models:
  qwen38, qwen4-35b-nvfp4, coding-default). Provider 2 is a local
  subprocess — shiibby itself makes no cloud calls for either v1 provider.
  A future cloud provider (REQ-CHAT-07) is per-provider opt-in with
  Keychain-stored keys and a persistent "cloud" badge.
  Chat history and session ids are in-memory only, namespaced per
  provider. Chat off by default.
```

## 11. Wellness nudge bubble

```
      ┌────────────────────────────────────┐
      │ 🐶 Worked an hour~ Stand up for    │
      │ 2–5 min and grab some water 💧     │
      └────────────────────────────────────┘
      shown max 10 s; fires only if input activity in last 5 min;
      suppressed during: focus guard, meeting mode, drag, or when a
      bubble is already visible
```