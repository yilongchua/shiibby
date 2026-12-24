# shiibby

A local-first macOS desktop companion: a cute pet that lives on your screen,
roams around and reacts to you, and enforces app schedules (for example, opening
Slack at 09:00 or closing a specific Chrome profile). Actions use safety rails,
undo and an audit log. The status item currently uses the template `house.fill`
icon; meeting hide/return choreography runs through the menu bar.

The Pet, Behavior, Schedule and Setup settings are available. Chat is currently
hidden and its providers are not initialized. Update checks are opt-in: shiibby
contacts GitHub only when you press **Check for updates**.

## Run and test

```bash
bash scripts/run.sh      # build and relaunch
bash scripts/test.sh     # run the unit suites
```

Optional installer image: `bash scripts/make-dmg.sh`. By default it includes
local MiniMax H3 artwork; share only where its licence allows. Use
`LOCAL_ARTWORK=0 bash scripts/make-dmg.sh` to omit that artwork.

## Design principles

- **Docs-first:** `docs/` is the source of truth; design changes land there
  before code.
- **Registries over switches:** target apps are enumerated live, actions and
  scopes dispatch through registries, chat providers plug into a provider
  registry, and settings evolve via schema-versioned migrations — future design
  changes land as data/registrations, never engine rewrites.
- **Local-first & conservative:** no automatic network calls; update checks
  require a button press, chat is currently hidden, enforcement rules ship
  disabled, and every scheduled action passes safety rails and an audit log.

## Documents

| Doc | Purpose |
|---|---|
| [docs/scaffolding.md](docs/scaffolding.md) | Target folder structure, module responsibilities, build pipeline |
| [docs/folder-structure.md](docs/folder-structure.md) | Per-file breakdown: what each module owns, dependency direction, where new code goes |
| [docs/wireframes.md](docs/wireframes.md) | UI/UX wireframes, behavior FSM, enforcement safety rails |
| [docs/requirements.md](docs/requirements.md) | Feature requirements (REQ-*) with priorities |
| [docs/plan.md](docs/plan.md) | Ordered implementation plan: file-level tasks per phase, verification, risks |
| [docs/roadmap.md](docs/roadmap.md) | Milestones M0–M4 with acceptance criteria |

## Platform

- macOS 13+ (built & tested on Apple Silicon, macOS 15.7)
- Swift 6.1.2 + Command Line Tools — no Xcode project, no third-party dependencies
- Compiled with `swiftc` into a hand-assembled `.app` bundle (see scaffolding.md)
- No automatic network calls: the update checker contacts GitHub only after a
  user presses its button; chat is currently hidden and does not start providers.
