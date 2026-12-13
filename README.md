# Tocsin

> A native, open-source, unofficial macOS client to receive, sort and archive your Pushover notifications.

![Tocsin main window in demo mode](docs/screenshot.png)

| | |
|---|---|
| **Status** | early release (0.5.0, 2026-12-12): interface checked in demo mode, **live connection to Pushover not yet battle-tested** |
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
- **Camera pictures (Blue Iris)**: Pushover does not hand image attachments to third-party clients, so
  Tocsin can fetch the picture of the alert from your own Blue Iris server instead and show it in the
  message and in the banner (see [Camera pictures](#camera-pictures-blue-iris)).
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

## Camera pictures (Blue Iris)

Blue Iris notifications carry a link such as `blueiris://?camera=FrontDoor&alerts`. In Settings → Images,
add your server (address, user, password). You may pick the Pushover application it sends with; left on
"Any", every message carrying such a link is served. For each of these messages, Tocsin then:

1. reads the camera name in the link;
2. logs in to the server's JSON interface and asks for that camera's alerts around the time of the
   notification (`alertlist`);
3. downloads the picture saved for the closest alert (`/alerts/@record`, high definition when available).

If no alert is close enough (3 minutes before to 1 minute after), no picture is shown rather than a wrong
one. Pictures are stored in `attachments/` in the data folder and deleted with their message. The server
must be reachable from the Mac, and the user needs access to clips; a dedicated, non-administrator user is
a good idea. Messages received before the server was set up get their picture when they are opened, as
long as the server still has the alert.

The `blueiris://` link itself only leads to the camera's latest recording. For these messages, opening
the link looks up the same alert again and opens its own recording in the server's web interface
(`/ui3.htm?rec=<record>`) in your browser; if the alert is not found, the original link is opened.

To try a server from the command line:

```sh
TOCSIN_BI_PASSWORD=… ~/Library/Caches/Tocsin-build/debug/tocsin-selftest \
  --blueiris http://192.0.2.10:81 viewer FrontDoor 1797112057 /tmp/alert.jpg
```

## Data and privacy

- Everything stays on the Mac: `~/Library/Application Support/Tocsin/` (`tocsin.sqlite`, `Archives/`,
  `icons/`, `sounds/`, `attachments/`). The `TOCSIN_HOME` variable points to another folder.
- The password is used once, sent to `api.pushover.net`, and is not kept. The session token goes into the
  macOS Keychain (service `com.github.mrdindon.tocsin`).
- Tocsin only talks to Pushover's servers (`api.pushover.net`, `client.pushover.net`) and, if you set one
  up, to your own image server. No telemetry, no other service.
- An image server's password is kept in the Keychain and never sent as is: the login is a challenge
  answered with a hash. Plain `http://` addresses are allowed, since such servers usually sit on the local
  network; macOS may ask once for permission to reach devices on the local network.
- Reading an archive without the app: `zcat Archives/2026-05.jsonl.gz | jq .`

## Known limitations

- **History starts at installation.** Pushover deletes a message from its servers as soon as the device
  confirms reception: notifications received earlier by another client cannot be imported, and a message
  deleted in Tocsin is gone.
- The live connection (login, WebSocket, banners, sounds, acknowledgment) follows the API documentation
  but has not been battle-tested on real accounts yet. Feedback is welcome.
- The signature is local: after a rebuild, macOS may ask again for Keychain access and notification
  permission.
- **Pushover image attachments are not available.** The Open Client API has no way to download them
  (a received message carries no attachment field). Only pictures that can be fetched from a Blue Iris
  server are shown; that path is checked against a test server, feedback from real ones is welcome.
- Read state is not synced between devices (not exposed by the Open Client API).

## Layout

| Path | Role |
|---|---|
| `Package.swift` | SwiftPM package: `TocsinCore` library, `Tocsin` app, `tocsin-selftest` tests. |
| `Sources/TocsinCore/` | UI-free core: `MessageStore` (SQLite), `Archiver` and `Gzip` (monthly archives), `Alerts` (rules and alert decision), `MessageText` (HTML and links), `Exporter`, `PushoverAPI` and `Keychain`, `ImageSource` (Blue Iris pictures), `Lang` (English/French texts). |
| `Sources/Tocsin/` | SwiftUI app: `AppState` (sync, WebSocket, actions), `Services` (banners, sounds, icons), views, demo data. |
| `Sources/tocsin-selftest/` | Executable tests for the core (XCTest is not shipped with the Command Line Tools alone). |
| `scripts/build-app.sh` | Builds, assembles `Tocsin.app` (icon, `Info.plist`, ad hoc signature), installs on request. |
| `scripts/make-icon.swift` | Draws the app icon. |
| `CLAUDE.md` | Guidelines for working on the project with Claude Code. |

## Development

```sh
swift build --scratch-path ~/Library/Caches/Tocsin-build
~/Library/Caches/Tocsin-build/debug/tocsin-selftest        # 117 checks on the core
```

All testable logic lives in `TocsinCore`, without SwiftUI or AppKit, and gets a check in
`Sources/tocsin-selftest/main.swift`. To inspect a window without an account, run the binary with
`--demo` and `TOCSIN_DEMO_SHOW=settings:general|alerts|rules|images|archive`, `alert` or `image`; add
`-AppleLanguages "(fr)"` or `"(en)"` to force a language.

Every user-facing string is written inline in both languages: `L("English", "Français")`.

Pushover's distribution guidelines, to be respected in any contribution: no Pushover logo as the icon, no
"Pushover" in the application name, a visible "unofficial" notice, and no account data outside the
user's own computer.

## History

- 2026-12-12, 0.5.0: a Blue Iris link opens the recording of the message's own alert in the server's web
  interface, instead of the camera's latest recording.
- 2026-12-12, 0.4.1: an image server with no application chosen serves every message with a Blue Iris
  link (it was silently ignored); when the server keeps no high-definition alert picture, the frame of
  the recording is used instead of the small thumbnail.
- 2026-12-12, 0.4.0: alert pictures fetched from a Blue Iris server; Tocsin always shows its window when
  opened by hand and starts reduced when opened at login.
- 2026-12-12, 0.3.1: minimizing the window also reduces to the menu bar; the raw data of each received
  message is kept in the database (context menu → Copy Raw Data) to help diagnose undocumented fields.
- 2026-12-12, 0.3.0: reduce to the menu bar when the window is closed (or with ⇧⌘M).
- 2026-12-12, 0.2.0: bilingual interface (English/French), documentation and code comments in English.
- 2026-12-12, 0.1.0: first version. Core covered by executable checks; main window, settings, login and
  emergency alert checked on screen in demo mode.
