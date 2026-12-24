# Shiibby: assessment and production plan

Assessed 2026-12-23 on branch `fix/scheduler-bugs`, including its uncommitted
changes. This is a proposal. Once agreed, move the work items into
`requirements.md`, `plan.md` and `roadmap.md`.

**Audience (decided 2026-12-23):** a private release to no more than five
colleagues and friends. The release steps below are sized for that.

## Verdict

Shiibby is a solid single-user prototype, not yet a product. The architecture
is worth keeping and no rewrite is needed. Three things block other people from
using it:

1. **The main feature cannot be used.** Users can only tick four built-in
   rules. They cannot add, edit or delete one.
2. **Some failures are silent.** Settings can be lost, and meeting protection
   can be off without anyone being told.
3. **It cannot be distributed.** There is no trusted signature, notarization,
   updater, installer or CI.

## What is in good shape

- About 8,000 lines of Swift with clear module boundaries and no third-party
  dependencies.
- All 20 test suites pass in about 14 seconds, including the build.
- Scheduling is cautious by design: rules ship disabled, every action passes
  safety checks, closes can be undone, and decisions are logged.
- Chat is off by default and is the only feature that uses the network.
- Memory footprint is 43 MB, within the 50 MB target.

## Findings

**Tested** = reproduced or measured. **Code** = read in the source, not
reproduced at runtime.

### Must fix before anyone else uses it

| # | Finding | Evidence | Where |
|---|---|---|---|
| F1 | One malformed rule makes the whole settings file fall back to defaults. The next save then overwrites the user's data. No backup is kept. | Tested | `Settings.load` |
| F2 | Enabling a close rule shortly after its time closes the app almost at once. An 18:00 rule enabled at 18:05 fired on the next tick. | Tested | `ScheduleEngine.evaluateRule` |
| F3 | Meeting detection reads other apps' window titles, which macOS withholds without Screen Recording permission. The app never checks for or explains this, so the meeting guard can pass during a real meeting. | Code | `MeetingDetector.currentWindowList` |
| F4 | The manual meeting switch, described as the guaranteed fallback, is not connected to any UI. `setManual` is never called. If connected as is, it would switch itself off after 60 seconds. | Code | `MeetingState` |
| F5 | The local signing key is imported with `-A`, which lets any app on the Mac use it without a prompt. Another process could sign itself as shiibby and may inherit its Accessibility access. | Code | `scripts/setup-signing.sh` |

### Product gaps

| # | Finding | Evidence |
|---|---|---|
| F6 | No rule editor, app picker, activity log, protected-app list or dry-run switch in Settings, although the requirements call for them. | Code |
| F7 | No launch at login, so schedules stop after a restart until the app is opened by hand. | Code |
| F8 | No first-run guidance for Accessibility or Screen Recording. Features quietly do nothing. | Code |
| F9 | Chrome profile tracking is lost when shiibby restarts, so a later close rule fails. | Code |
| F10 | The promised 10-second warning before closing an app while the user is still typing is missing. | Code |
| F11 | OpenAI-compatible chat sends only the latest message, so it has no memory. Replies close 6 seconds after finishing. | Code |
| F12 | The default chat endpoint is a private LAN address that will not work for anyone else. | Code |
| F13 | "Hide while typing / fullscreen / media" is shown as a switch but cannot be turned off. | Code |

### Engineering and release gaps

| # | Finding | Evidence |
|---|---|---|
| F14 | The app used about 7% of a CPU core over 20 seconds and averaged 13% over its first 10 minutes. The 60 fps loop keeps running even while the pet is hidden. Partly fixed 2026-12-24: the pet redraws only when its picture changes (idle 7.9% → 5.2%, eating 5.4% → 2.7%, one run each). | Tested |
| F15 | Signed with a local certificate, without hardened runtime or notarization. Downloaded copies will be blocked by Gatekeeper. | Tested |
| F16 | Apple Silicon only. The source type-checks for Intel without errors, so a universal build looks feasible. | Tested |
| F17 | No CI, updater, app icon, crash reporting, changelog or license file. The bundle ID is the placeholder `local.shiibby`. | Code |
| F18 | The audit log grows without limit. Write failures for settings and the log are ignored. | Code |
| F19 | A settings file from a newer version loses its unknown fields when an older version saves it. This matters for rollback. | Tested |
| F20 | No handling for a display being unplugged while the pet is on it. | Code |
| F21 | The README still says "No code yet". | Code |

There is also no audit log on this Mac, and all four rules are disabled. The
scheduler is well tested with fakes but shows **no sign of real daily use**.

## Plan

### Phase 0: Land the current work (small)

- Review and commit the scheduler fixes on `fix/scheduler-bugs`, then merge.
- Correct the README.
- Add CI that builds and runs the tests on every pull request.

**Done when:** `main` is green in CI and matches the app being run.

### Phase 1: Make it trustworthy (medium)

- Back up settings before saving. Skip only the bad rule, and tell the user
  when recovery happened (F1). Refuse to overwrite a newer schema (F19).
- When a rule is enabled or edited after today's time, start it from the next
  occurrence (F2).
- Show meeting protection as on, off or missing permission. Connect the manual
  switch and keep it on until the user ends it (F3, F4).
- Restrict the signing key to `codesign` and recreate the existing one (F5).
- Restore Chrome tracking after restart by checking process ID, start time and
  profile folder together (F9).
- Add the pre-close warning (F10). Rotate the log and report write failures (F18).

**Done when:** each fix has a regression test, and real open and close rules
have run for five working days with every outcome explained in the log.

### Phase 2: Finish the product (large)

- Rule editor: add, edit, duplicate, delete, app picker, days, time, dry-run
  and "test now" (F6).
- App integrations in the rule editor, starting with a Chrome profile picker.
  See "App integrations" below.
- Characters tab with nine built-in characters and user-added ones. See
  "Characters" below.
- Activity view and protected-app list (F6).
- Launch at login (F7).
- First-run setup that explains each permission, why it is needed and what
  works without it (F8).
- Reduce CPU use: stop the loop when hidden, slow it when idle, redraw only on
  change (F14).
- Make the chat server address each user's own setting (F12). Settings already
  has endpoint and model fields; ship them blank, remove the built-in private
  address and model from code, docs and tests, and add a "Test connection"
  button. Keep chat off until an address is entered, and keep the saved address
  of existing users.
- Fix chat memory and reply timing (F11).
- Fix the inactive switch and display changes (F13, F20).

**Done when:** a new user can install the app, create a rule and understand
what happened without help. CPU targets: under 1% hidden, under 3% idle.

### Phase 3: Package it for five people (small)

- Choose the permanent bundle ID, name and icon first, because changing the ID
  resets users' permissions.
- Sign with an Apple Developer ID and notarize. In-app updates make this more
  important: a stable, trusted signature keeps installs smooth and permissions
  intact from one version to the next.
- Add in-app updates to Settings. See "In-app updates" below.
- Share the first install as a DMG with a one-page setup guide.
- Ask whether anyone has an Intel Mac. Build for Intel only if so.
- Include a short privacy note covering keyboard monitoring, window titles and
  reading Chrome profile names.

**Done when:** one person other than the author installs it from the guide, then
updates from Settings, without losing settings or permissions.

### Phase 4: Small rollout (small)

- Start with one or two people, then the rest after a week without problems.
- Keep new rules in dry-run for each person's first week.
- Add an "Export diagnostics" button in place of a crash reporting service.
- Test sleep/wake, multiple displays and the macOS versions these people use.

**Release gate:** no unintended closes, no lost settings, and every scheduled
action explained in the log.

## In-app updates

**Goal (requested 2026-12-23):** when a new version is released, a user can
update from the Settings window without downloading or replacing files by hand.

**In Settings:** the current version, a "Check for updates" button, a "Check
automatically" switch, and, when there is a new version, its release notes and
an "Install and relaunch" button. The version shown must come from the app
bundle; today it is typed into the About tab by hand.

**Approach (Sparkle confirmed 2026-12-23):** use Sparkle, the established updater for Mac apps, with files
hosted on GitHub Releases. Writing our own is not recommended: replacing a
running app safely and verifying downloads is security-sensitive.

- Sign every update with a dedicated key kept outside the repository. The app
  rejects anything that does not match. Losing this key can strand existing
  users, so back it up.
- Publish from a version tag, so build, tests, signing and release notes happen
  the same way each time.
- Never relaunch while a rule is closing an app or an undo is still available.
- Back up settings before updating (depends on F1 and F19).

**What this changes**

- Sparkle becomes the one third-party dependency (REQ-SYS-04).
- The app will contact GitHub to check for updates, so "no network calls except
  chat" is no longer true (REQ-SYS-05). Ask on first run, and send no usage data.
- The GitHub repository is currently public, so updates can be downloaded
  without a login. If it becomes private, host the update files somewhere the
  five users can reach. Never put a GitHub token in the app.

**Order:** the updater must be in the first version people install; anyone with
an earlier build has to update by hand once.

## App integrations

**Goal:** when a user picks an app in the rule editor, the editor offers options
specific to that app. Picking Chrome shows a list of the user's profiles by name.

**Design:** each integration states which app it supports, which options it
offers, and how to open, close and check that target. The existing action and
scope registries already support this at the engine level; the missing part is
letting an integration supply choices to the editor. Apps without an
integration keep the standard whole-app open and close.

### Chrome profiles

Today's Chrome rules do **not** use the person's real profiles. They start a
separate, empty Chrome with its own logins, so a picker placed on top of the
current code would be misleading.

| Capability | Approach | Status |
|---|---|---|
| List profiles by name | Read Chrome's `Local State` file | Tested: all 9 profiles on this Mac have a folder and a name |
| Open a real profile | Start Chrome with `--profile-directory` and no separate data folder | Tested twice with a spare profile: works |
| Close only that profile | Close its windows through Accessibility, identifying them by the profile name in the window title | Tested twice: only the spare window closed, the other 4 stayed open. 1 of 4 existing windows could not be matched |
| Undo a close | Reopen the profile; restoring its tabs depends on Chrome | Reopening works; tab restore not tested |

Real profiles share one Chrome process, so quitting the process would close
all of them. Rules must never do that for a profile. If windows cannot be
matched to a profile with certainty, the rule should skip and say why. The
separate-Chrome method can stay as an "isolated" option.

Store the profile folder as the identifier and the name for display only,
since people rename profiles. If a profile is deleted, pause the rule.

**Trial result (2026-12-23):** feasible with real profiles. Before close rules
ship:

- Find out why one window did not match. Likely causes are a title that combines
  the profile and account names, or an Incognito window; neither is confirmed.
- A new profile was not in Chrome's list straight after opening but was there
  on the next check, so retry the match before giving up.
- Test several windows per profile, minimised and full-screen windows, windows
  on other desktops, pages that ask before closing, and Chrome in other languages.
- Report a close as done only after confirming no window of that profile is left.
- Closing needs Accessibility; opening does not.

**Order:** the picker with open rules, then close rules once the checks above pass.

### Other candidates

Choose these from what the five users ask for. Each needs its own feasibility
check: other Chromium browsers (likely to reuse the Chrome work), opening a
specific Slack workspace, or opening a chosen file, folder or web page with a rule.

## Characters

**Goal (requested 2026-12-23):** a Characters tab in Settings where the user
picks from about nine characters or adds their own.

**Today:** there are two "skins", but both are the same dog in different colours.
The dog is drawn by code, not from image files, and has 12 visible animations
(idle, walk, run, jump, wave and so on). The skin picker sits in the Behavior tab
and moves to the new tab.

**The tab:** a grid of characters with a moving preview and name. Clicking one
shows it on the desktop straight away. An "Add character" tile comes last.
Added characters can be renamed or removed; built-in ones cannot.

### Built-in characters

Each of the nine is fully animated with AI-made artwork (Qwen image models and
MiniMax H3), not drawn in code. There are 12 motions per character, so 108
finished motion files. `character-assets.md` has the style rules, the motion
list, the files and the licence question that must be settled before sharing.

Designed so far: Shiba Inu, Bernese Mountain Dog, Border Collie and two original
rabbits. See the [designs, prompts and reference links](character-assets.md#reference-links).

### Adding a character

1. **First version: one picture.** The user picks a PNG with a transparent
   background. The app moves that one picture: bob, tilt, bounce, squash and
   flip. It cannot move legs or blink. Before saving, the user sees a preview and
   can adjust size, feet position and facing direction.
2. **Later: a full character.** A folder with separate frames for each animation,
   falling back to the idle picture for any that are missing.

- Accept image files only, limit file size and dimensions, and store a copy in
  shiibby's own data folder so moving the original does not break it.
- If a character is missing or damaged, show Shiibby and say why.
- Fit the clickable area to the picture instead of the dog's fixed area.
- Added characters stay on that Mac and survive updates.
- Dog jokes and the dog menu-bar icon need neutral or per-character versions.

**Order:** pilot one character with three motions, support image-based characters
in the app, then the tab, the remaining artwork and "Add character". Start after the
reliability fixes, which also change Settings. Measure CPU use for each character.

### Later

Public release, more skins, more meeting apps, cloud chat with
Keychain-stored keys, calendar awareness, shared rule templates and managed deployment.

## Recommended approach

- **Distribute directly, not through the Mac App Store.** Its sandbox conflicts
  with closing other apps and reading the Dock and desktop icons.
- **Lead with the scheduler.** It is the differentiator; the pet makes it
  pleasant. Chat is optional and off until the user sets it up.
- **Keep the current stack**, with Sparkle as the only third-party dependency.
- **Stay local.** No backend is needed; GitHub Releases can host updates.

## Decisions needed

| Decision | Recommendation |
|---|---|
| Is chat in the first release? | Yes, but off until the user enters a server address |
| Pay for Apple Developer Program membership? | Yes, before the first version is shared |
| Keep the GitHub repository public? | Your call; updates are simplest if it stays public. The private address stays in git history even after it is removed from the files |
| Which Chrome close behaviour? | Real profiles, skipping any window that cannot be matched |

If colleagues use it on managed Macs, involve IT early. The app monitors
keyboard activity and asks for Accessibility access, so it will probably need
approval.
