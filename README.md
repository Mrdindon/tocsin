# Tocsin

> A native, open-source, unofficial macOS client to receive, sort and archive your Pushover notifications.

![Tocsin main window in demo mode](docs/screenshot.png)

| | |
|---|---|
| **Status** | early release (0.3.1, 2026-12-12): interface checked in demo mode, **live connection to Pushover not yet battle-tested** |
| **Target** | macOS 14 or later (Apple Silicon or Intel) |
| **Languages** | English and French (follows the system, or forced in Settings) |
| **Tech** | Swift 6 / SwiftUI, SwiftPM, system SQLite and zlib (no external dependency) |
| **License** | MIT |

**Tocsin is an unofficial Open Client. It is not released or supported by Pushover.**
It uses the [Open Client API](https://pushover.net/api/client) and, like any desktop client, requires a
Pushover for Desktop license (30-day trial, then purchase on <https://pushover.net/>). Accounts and
licenses are managed on pushover.net only.

## Why

The Pushover app for Mac is the iPad app in a wrapper: scrolling with a mouse is painful, and there is no
real search, archiving or export. Tocsin replaces it with a proper three-pane Mac app (mailboxes and
applications, list, detail). A *tocsin* is the bell that used to be rung to warn a village.

- **Native list**: mouse and trackpad scrolling, keyboard navigation, multiple selection, instant search,
  grouping by day, unread counters per application.
- **Archiving**: manual, or automatic after N days; archived messages stay searchable.
- **Compression**: old archived messages move out of the database into one gzip file per month
  (`YYYY-MM.jsonl.gz`), still viewable in the app (read-only) and restorable.
- **Export**: the selection or the displayed list, as JSON, CSV or Markdown.
- **Links**: clickable URLs, Pushover HTML rendered, a list of the message's links with the real address
  always visible, copy, open in the background, confirmation before opening a link that is not a web
  page (`ssh://`, `vnc://`…).
- **Alerts**: rules (application, text or regular expression, priority → silent, banner only, banner and
  sound, persistent alert; mark as read or archive on arrival; forced sound), per-application mute,
  Do Not Disturb schedule, temporary pause, Pushover sounds.
- **Emergencies (priority 2)**: floating window until acknowledged; the acknowledgment is sent to Pushover
  (which stops the reminders on every device). Mute, pause and Do Not Disturb never block them.
- **Menu bar**: unread counter, latest messages, alert pause. Closing or minimizing the window reduces Tocsin to its menu
  bar icon: it leaves the Dock and keeps receiving notifications (can be turned off in Settings).

## Install

Xcode is not required: the Command Line Tools are enough (`xcode-select --install`).

```sh
git clone https://github.com/Mrdindon/tocsin.git
cd tocsin
scripts/build-app.sh install      # builds and installs /Applications/Tocsin.app
```

To try it without an account, with made-up data and no connection:

```sh
open -n /Applications/Tocsin.app --args --demo
```

There is no published binary: the app is built locally and gets a local (ad hoc) signature.

## Usage

First launch: enter your Pushover email and password (and the two-factor code if the account has one),
then pick a device name. Tocsin becomes one more device on the account; the official app can stay
installed next to it.

| Shortcut | Action |
|---|---|
| ⇧⌘U | Mark as read / unread |
| ⇧⌘L | Star / unstar |
| ⌘E or ⌫ | Archive |
| ⌘O, Return or double-click | Open the first link of the message |
| ⇧⌘K | Mark all as read |
| ⌘R | Refresh |
| ⇧⌘M | Reduce to the menu bar |
| ⌘, | Settings (language, alerts, rules, archiving) |

Right-clicking a message gives its links, copy, export, and muting of its application.

### How an alert is decided

When a message arrives, in order:

1. The Pushover priority sets the base behavior: lowest (nothing), low (banner without sound), normal and
   high (banner and sound), emergency (persistent window until acknowledged).
2. A muted application produces neither banner nor sound.
3. The first enabled rule that matches overrides the above.
4. Pause and Do Not Disturb silence the rest, except priorities configured to bypass them.
5. A message received more than 10 minutes late (Mac asleep) is filed quietly.

An unacknowledged emergency goes through steps 2, 4 and 5 untouched. Only a rule written for it can silence it.

## Data and privacy

- Everything stays on the Mac: `~/Library/Application Support/Tocsin/` (`tocsin.sqlite`, `Archives/`,
  `icons/`, `sounds/`). The `TOCSIN_HOME` variable points to another folder.
- The password is used once, sent to `api.pushover.net`, and is not kept. The session token goes into the
  macOS Keychain (service `com.github.mrdindon.tocsin`).
- Tocsin only talks to Pushover's servers (`api.pushover.net`, `client.pushover.net`). No telemetry, no
  other service.
- Reading an archive without the app: `zcat Archives/2026-05.jsonl.gz | jq .`

## Known limitations

- **History starts at installation.** Pushover deletes a message from its servers as soon as the device
  confirms reception: notifications received earlier by another client cannot be imported, and a message
  deleted in Tocsin is gone.
- The live connection (login, WebSocket, banners, sounds, acknowledgment) follows the API documentation
  but has not been battle-tested on real accounts yet. Feedback is welcome.
- The signature is local: after a rebuild, macOS may ask again for Keychain access and notification
  permission.
- **Image attachments are not shown.** The Open Client API does not document any way to download them, and
  Pushover has said it does not plan to add one; only the official apps receive images.
- Read state is not synced between devices (not exposed by the Open Client API).

## Layout

| Path | Role |
|---|---|
| `Package.swift` | SwiftPM package: `TocsinCore` library, `Tocsin` app, `tocsin-selftest` tests. |
| `Sources/TocsinCore/` | UI-free core: `MessageStore` (SQLite), `Archiver` and `Gzip` (monthly archives), `Alerts` (rules and alert decision), `MessageText` (HTML and links), `Exporter`, `PushoverAPI` and `Keychain`, `Lang` (English/French texts). |
| `Sources/Tocsin/` | SwiftUI app: `AppState` (sync, WebSocket, actions), `Services` (banners, sounds, icons), views, demo data. |
| `Sources/tocsin-selftest/` | Executable tests for the core (XCTest is not shipped with the Command Line Tools alone). |
| `scripts/build-app.sh` | Builds, assembles `Tocsin.app` (icon, `Info.plist`, ad hoc signature), installs on request. |
| `scripts/make-icon.swift` | Draws the app icon. |
| `CLAUDE.md` | Guidelines for working on the project with Claude Code. |

## Development

```sh
swift build --scratch-path ~/Library/Caches/Tocsin-build
~/Library/Caches/Tocsin-build/debug/tocsin-selftest        # 96 checks on the core
```

All testable logic lives in `TocsinCore`, without SwiftUI or AppKit, and gets a check in
`Sources/tocsin-selftest/main.swift`. To inspect a window without an account, run the binary with
`--demo` and `TOCSIN_DEMO_SHOW=settings:general|alerts|rules|archive` or `alert`; add
`-AppleLanguages "(fr)"` or `"(en)"` to force a language.

Every user-facing string is written inline in both languages: `L("English", "Français")`.

Pushover's distribution guidelines, to be respected in any contribution: no Pushover logo as the icon, no
"Pushover" in the application name, a visible "unofficial" notice, and no account data outside the
user's own computer.

## History

- 2026-12-12, 0.3.1: minimizing the window also reduces to the menu bar; the raw data of each received
  message is kept in the database (context menu → Copy Raw Data) to help diagnose undocumented fields.
- 2026-12-12, 0.3.0: reduce to the menu bar when the window is closed (or with ⇧⌘M).
- 2026-12-12, 0.2.0: bilingual interface (English/French), documentation and code comments in English.
- 2026-12-12, 0.1.0: first version. Core covered by executable checks; main window, settings, login and
  emergency alert checked on screen in demo mode.
