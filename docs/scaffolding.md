# Shiibby Scaffolding

Current repository layout. The app is implemented; `docs/` remains the design
source of truth and should change before corresponding code changes.

```
shiibby/
├── README.md
├── docs/                          ← design docs (source of truth, this folder)
│   ├── scaffolding.md             ← this file
│   ├── folder-structure.md        ← per-file module breakdown + new-code rules
│   ├── wireframes.md              ← UI wireframes + behavior FSM + rail specs
│   ├── requirements.md            ← REQ-* feature requirements
│   ├── plan.md                    ← ordered implementation plan (tasks per phase)
│   └── roadmap.md                 ← milestones + acceptance criteria
│
├── src/                           ← Swift sources
│   ├── main.swift                 ← entry point: NSApplication bootstrap
│   │
│   ├── app/
│   │   ├── AppDelegate.swift      ← lifecycle, LSUIElement (menu-bar-only) setup
│   │   └── StatusBarController.swift  ← `house.fill` template icon + dropdown
│   │                                  (Focus session / Settings / Hide / Quit)
│   │
│   ├── pet/
│   │   ├── PetWindow.swift        ← transparent NSPanel, one per screen (Dock+1 level)
│   │   ├── PetView.swift          ← drawing surface (Canvas / sprite blit)
│   │   ├── PetSprite.swift        ← current roster + frame atlas/loading and visible bounds
│   │   ├── PetArtwork.swift       ← motions.json, decoded-frame cache, bounded bounds cache
│   │   ├── PetAnimator.swift      ← 60 fps loop (.common-mode Timer; monotonic
│   │   │                            systemUptime — switched off CVDisplayLink)
│   │   ├── PetController.swift    ← per-tick FSM↔view↔physics orchestration,
│   │   │                            feet-anchored Dock-top positioning,
│   │   │                            platform/desktop-icon providers, re-anchoring
│   │   ├── PetContextMenu.swift   ← right-click menu: manual meeting (REQ-BEH-07)
│   │   └── DesktopIconReader.swift ← REQ-BEH-09 position source (opt-in AX):
│   │                                Finder desktop-icon frames via Accessibility,
│   │                                never prompts without a user click
│   │
│   ├── behavior/
│   │   ├── BehaviorFSM.swift      ← state machine + weighted random selection
│   │   ├── InteractionHandler.swift ← click / double-click / drag (NSEvent → FSM)
│   │   ├── PettingDetector.swift  ← petting-gesture math (84 px / 1.25 s / 12 s cd)
│   │   ├── FocusGuard.swift       ← instant auto-hide: typing / fullscreen / media
│   │   ├── ExitAnimation.swift    ← menu-bar exit & entrance choreography: run to
│   │   │                            status item → shrink-rise → pulse; entrance =
│   │   │                            gravity drop + squash (REQ-MTG-03)
│   │   ├── BubbleManager.swift    ← bubble queue, suppression, show/hide timers
│   │   └── WellnessNudger.swift   ← activity-gated break & hydration reminders
│   │
│   ├── physics/
│   │   └── ThrowPhysics.swift     ← gravity drop, throw velocity, bounce, squash
│   │                                (also powers the entrance animation)
│   │
│   ├── schedule/                  ← enforcement core (REQ-SCH-*)
│   │   ├── RuleStore.swift        ← rule CRUD, only writer of settings.json,
│   │   │                            backup + kept originals, idempotence keys
│   │   ├── AppCatalog.swift       ← live enumeration of installed/running apps
│   │   │                            (NSWorkspace); bundleId resolution; per-rule
│   │   │                            app-not-found pause/resume (REQ-SCH-14)
│   │   ├── ActionRegistry.swift   ← ActionHandler registry (open/close v1; future
│   │   │                            actions register here, engine untouched) +
│   │   │                            ScopeResolver registry (wholeApp/chromeProfile)
│   │   ├── ScheduleEngine.swift   ← wall-clock tick, catch-up on wake, fire pipeline
│   │   ├── SafetyRails.swift      ← rail pipeline: allowlist / protection / dry-run /
│   │   │                            target-check / meeting / typing-defer / undo
│   │   ├── AppExecutor.swift      ← open (NSWorkspace / open -na) + close
│   │   │                            (graceful terminate, grace, force opt-in)
│   │   ├── ChromeProfiles.swift   ← isolated-instance launch/terminate, mechanism
│   │   │                            detection, window-sweep fallback (beta)
│   │   ├── ProcessIdentity.swift  ← process start time + arguments (sysctl)
│   │   ├── UndoBar.swift          ← 60 s undo window + relaunch
│   │   └── AuditLog.swift         ← rotating JSONL log + activity view source
│   │
│   ├── meeting/                   ← detection & auto-hide (REQ-MTG-*)
│   │   ├── MeetingDetector.swift  ← signal sources: manual / title patterns /
│   │   │                            frontmost+pattern / camera-mic (exploratory)
│   │   └── MeetingState.swift     ← active flag, 60 s end-debounce, bubble queue hooks
│   │
│   ├── chat/                      ← retained optional chat modules (REQ-CHAT-*); currently hidden in Settings
│   │   ├── ChatProvider.swift     ← provider protocol + ChatEvent stream types
│   │   │                            (thinking / chunk / done / error)
│   │   ├── ProviderRegistry.swift ← registration, active provider, per-provider
│   │   │                            namespaced session ids, fallback order
│   │   ├── providers/
│   │   │   ├── OpenAICompatible.swift ← provider 1: SSE streaming client (vLLM
│   │   │   │                            default; covers LM Studio / Ollama / any
│   │   │   │                            OpenAI-shaped endpoint)
│   │   │   └── HermesCLI.swift    ← provider 2: `hermes chat --oneshot --format
│   │   │                            stream-json` subprocess; NDJSON parser
│   │   │                            (system/init · text · result); --resume
│   │   │                            multi-turn; optional --safe-mode
│   │   ├── Availability.swift     ← per-provider probing (/v1/models · hermes
│   │   │                            --version) at launch / wake / 5 min
│   │   └── ChatBubbleController.swift ← 💬 badge, input bubble, streaming view,
│   │                                active-provider label
│   │   (future, policy REQ-CHAT-07 — not shipped in v1:
│   │    providers/OpenAI.swift, providers/Anthropic.swift, Keychain.swift)
│   │
│   └── settings/
│       ├── Settings.swift         ← JSON-persisted settings, schemaVersion +
│       │                            additive migrations, rules store model
│       ├── SettingsFile.swift     ← tolerant reading + recovery (REQ-SYS-06)
│       ├── UpdateChecker.swift    ← opt-in GitHub latest-release check
│       ├── Permissions.swift      ← permission status + requests (REQ-SYS-07)
│       └── SettingsRootView.swift ← SwiftUI settings panel (tabbed)
│
├── assets/
│   ├── icons/                     ← app icon inputs (scripts/make-icons.py)
│   ├── sprites/                   ← optional bundled defaults (may be empty)
│   └── Info.plist                 ← bundle plist template (LSUIElement = 1)
│
├── asset/                    ← pet artwork and generation tools (committed)
│   ├── shibby/ bernese/ border-collie/ carrot/ bunny/ capybara/ penguin-3/ seal/
│   └── tools/                     ← local artwork preparation tools
│
├── dist/                          ← generated disk images (committed in this snapshot)
├── scripts/
│   ├── build.sh                   ← swiftc → .app; copies local runtime artwork when present
│   ├── run.sh                     ← build + pkill old + launch
│   ├── test.sh                    ← compile src+tests → run 24-suite runner
│   ├── make-dmg.sh                ← optional disk-image packaging
│   ├── make-icons.py              ← app icon generation
│   ├── shrink-artwork.py          ← reduce local runtime PNG size
│   ├── setup-signing.sh           ← stable local codesign identity
│   ├── package.sh                 ← legacy zip package helper
│   └── verify/                    ← throwaway live-probe harnesses
│
└── tests/                         ← 24 suites; main.swift is the only runner,
    │                                each suite exposes run<Name>Tests() -> [String]
    ├── BehaviorFSMTests.swift     ← FSM transitions, weighting, dock-jump + fidget
    ├── PetArtworkTests.swift       ← current pet roster + runtime artwork contract
    ├── UpdateCheckerTests.swift    ← release-version parsing + update/error states
    ├── CorePhysicsTests.swift      ← throw physics and interaction detector reset
    ├── PlatformTests.swift        ← platform perching physics + FSM (REQ-BEH-09)
    ├── PanelLevelTests.swift      ← Dock-perch z-order (pet Dock+1 / overlay Dock+2)
    ├── ScheduleEngineTests.swift  ← firing, idempotence, catch-up, registry dispatch,
    │                                app-not-found pause/resume
    ├── SafetyRailsTests.swift     ← rail pipeline order + per-rail verdicts
    ├── SettingsRecoveryTests.swift ← bad rules, backup, newer schema (REQ-SYS-06)
    ├── PermissionsTests.swift     ← Setup tab logic, fakes only (REQ-SYS-07)
    ├── AuditLogTests.swift        ← JSONL format, rotation, write failures
    ├── AppCatalogTests.swift      ← live app enumeration + bundleId resolution
    ├── LogicTests.swift           ← Settings persistence + mergedForSave (REQ-SCH-16)
    ├── ChatTests.swift            ← chat gating + registry routing
    ├── ProviderRegistryTests.swift ← provider registry + availability
    ├── HermesCLIProviderTests.swift ← NDJSON parsing, session-id, --resume, timeouts
    └── main.swift                 ← runner + embedded PettingDetector / ExitAnimation
                                     / MeetingState / WellnessNudger suites
```

## Folder responsibilities

| Folder | Owns | Maps to requirements |
|---|---|---|
| `docs/` | Design decisions. Updated before code changes. | — |
| `src/app/` | Process lifecycle, `house.fill` menu-bar status item and 4-item menu | REQ-SYS-01, REQ-SYS-03 |
| `src/pet/` | Everything that draws the pet: windows, frames, animation clock | REQ-PET-01..03 |
| `src/behavior/` | What the pet does, when it hides, bubble lifecycle, menu-bar exit/entrance animation | REQ-BEH-01..07, REQ-MTG-03 |
| `src/physics/` | Post-drag motion: fall, throw, bounce, landing squash; entrance drop | REQ-BEH-02, REQ-MTG-03 |
| `src/schedule/` | Rules, app catalog, action/scope registries, engine, safety rails, app open/close, Chrome profiles, undo, audit | REQ-SCH-01..15 |
| `src/meeting/` | Meeting detection signals + auto-hide state | REQ-MTG-01/02, REQ-BEH-07 |
| `src/chat/` | Retained provider registry and adapters; Settings currently hides chat and does not initialize providers | REQ-CHAT-01..07 |
| `src/settings/` | Settings model, schemaVersion migrations, JSON persistence, settings UI | REQ-SYS-02 |
| `assets/` | Bundle plist and app icon sources; optional sprites directory | REQ-PET-03 |
| `scripts/` | Reproducible local build. No Xcode project needed. | REQ-SYS-04 |
| `tests/` | Pure-logic unit tests (FSM, physics, schedule engine, provider parsing). Runnable via `swiftc` + a test main. | — |

## Build pipeline

One `swiftc` invocation compiles all sources into a single binary, which is
placed into a hand-assembled app bundle:

```
shiibby.app/
└── Contents/
    ├── Info.plist        ← LSUIElement = 1 (menu bar only, no Dock icon)
    ├── MacOS/shiibby     ← compiled binary
    └── Resources/        ← AppIcon.icns and sprites (when artwork is available)
```

`scripts/build.sh` compiles the Swift sources, assembles `build/shiibby.app`,
copies the app icon, and copies each local `asset/<pet-id>/` runtime tree
into `Contents/Resources/sprites/<pet-id>` when local art is present. It excludes
`source/` and `*.mp4`, and shrinks PNGs when Pillow is installed. `LOCAL_ARTWORK=0`
omits local art. Signing uses the stable `shiibby-local` identity when available,
otherwise it falls back to ad-hoc signing.

## Conventions

- **One module, no package manager.** All sources compile together; zero external
  dependencies. Revisit SwiftPM only if tests grow unwieldy.
- **AppKit for the overlay, SwiftUI only for settings.** The pet window must stay
  a lightweight `NSPanel` (non-activating, Dock+1 level — above the Dock's band
  so a perched pet stays visible); SwiftUI Canvas is fine
  for drawing inside it, but the window chrome stays AppKit.
- **Settings live in JSON** at `~/Library/Application Support/shiibby/settings.json`
  with a `schemaVersion` (additive migrations on load); the schedule audit log is
  a separate JSONL file (`schedule-log.jsonl`, rotated at 1 MB).
- **Timing:** animation and behavior timing uses a monotonic clock
  (`processInfo.systemUptime`), never wall-clock, so sleep/wake can't break the
  FSM. **Exception:** the schedule engine is wall-clock based by necessity
  (rules mean real times); it re-anchors on wake and applies the catch-up
  window instead of drifting.
- **Privacy:** no automatic network calls. The update checker contacts GitHub
  only after a button press; chat is currently hidden and does not initialize
  providers. Any future cloud provider (REQ-CHAT-07) is per-provider opt-in with
  Keychain-stored keys. No telemetry, no crash reporting.
- **Enforcement is conservative by default:** rules ship as examples but
  disabled; `force` is opt-in per rule; the never-close protection list always
  wins; every decision is logged (rail 8).
- **Registries over switches (the extensibility contract):** apps are enumerated
  live (AppCatalog), actions/scopes dispatch through registries
  (ActionRegistry / ScopeResolver), chat providers plug into the ProviderRegistry,
  and settings evolve via schemaVersion migrations. A future design change — new
  target app, new action, new chat provider — lands as a registry entry or a
  migration, never an engine rewrite.
- **Meeting detection degrades cleanly:** manual toggle is the contract-grade
  fallback; missing apps (e.g. Slack not installed) are no-ops, never errors.
- **Chat providers degrade cleanly:** each provider probes independently; the
  bridge never bundles or requires Hermes — absent `hermes` CLI simply disables
  provider 2 (REQ-CHAT-02/05).
