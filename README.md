# shiibby

A local-first desktop companion for macOS: a cute pet that lives on your screen,
roams around, reacts to you — and enforces your app schedule: opens Slack at
9:00, closes it at 18:00, closes a specific Chrome profile on weekdays — with
undo, safety rails, and a full audit log. During meetings it runs into the menu
bar and disappears (dog icon); it drops back down when the meeting ends.
Optionally chats from a bubble through swappable providers — your local vLLM or
the Hermes CLI bridge in v1, with cloud providers (ChatGPT, Claude) designed in
as opt-in adapters.

**Status:** docs-first. No code yet. Everything below is design.

## Design principles

- **Docs-first:** `docs/` is the source of truth; design changes land there
  before code.
- **Registries over switches:** target apps are enumerated live, actions and
  scopes dispatch through registries, chat providers plug into a provider
  registry, and settings evolve via schema-versioned migrations — future design
  changes land as data/registrations, never engine rewrites.
- **Local-first & conservative:** zero network calls except optional chat;
  enforcement rules ship disabled; every scheduled action passes safety rails
  and an audit log.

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
- 100% local: shiibby itself makes zero network calls — chat is optional and
  runs either against a user-configured local endpoint or a local Hermes CLI
  subprocess; cloud providers are a future, explicitly opt-in policy (REQ-CHAT-07)
