# Tocsin — guidelines for Claude

See `README.md` for context. This file only holds what guides Claude's work.

## Environment
- Target: macOS 14+, Swift 6 in language mode 5 (`swift-tools-version:5.10`), Command Line Tools only (no Xcode, so no `xcodebuild` and no XCTest).
- Build / test: `swift build --scratch-path ~/Library/Caches/Tocsin-build`, then `~/Library/Caches/Tocsin-build/debug/tocsin-selftest`.
- App: `scripts/build-app.sh` (assembles `~/Library/Caches/Tocsin-build/Tocsin.app`), `scripts/build-app.sh install` (copies it to `/Applications`).
- Visual check without an account: run the bundle's binary with `--demo` and, if needed, `TOCSIN_DEMO_SHOW=settings:general|alerts|rules|images|archive`, `alert` or `image`; force a language with `-AppleLanguages "(en)"` or `"(fr)"`; capture the window with `screencapture -l <id>`. Pick the window by the process id of the instance you started: the user's own Tocsin may be running, and its window must not be captured.
- Always pass `--scratch-path` outside the project: the project folder may be synced (cloud), and a local `.build` would be too.
- After adding a source folder, run `touch Package.swift`: SwiftPM otherwise keeps the old target list.

## Conventions
- Code, comments, documentation and commit messages in English.
- The interface is bilingual. Every user-facing string is written inline as `L("English", "Français")` (`Sources/TocsinCore/Lang.swift`); never add a string in one language only. Check both languages on screen after touching a view.
- All testable logic goes in `TocsinCore` (no SwiftUI, no AppKit) and gets a check in `Sources/tocsin-selftest/main.swift`.
- No external dependency: system SQLite, zlib, Security and UserNotifications.
- API reference: https://pushover.net/api/client (re-read it before touching `PushoverAPI.swift` or the WebSocket loop in `AppState`).

## Do not
- Do not run the app without `--demo` for a test: a real session in the Keychain would be used, and messages confirmed to Pushover are deleted from its servers. Database and network code is tested through `tocsin-selftest` or a local mock server (`TOCSIN_DEMO_BI="address|user|password"` points demo mode at one).
- Public repository: never commit anything that describes a real infrastructure (host names, addresses, domains, names of personal services). Examples, tests and demo mode only use made-up data (`example.com`, `192.0.2.x`).
- Never commit secrets. The session lives in the Keychain, never in a file or a log.
- Do not attempt a real connection to Pushover without an explicit request: every registration creates a device on the account.
- Do not confirm reception to Pushover (`update_highest_message`) before the messages are written to the database: it is irreversible.
- Do not use the Pushover logo or put "Pushover" in the application name; keep the "unofficial" notice (Open Client API distribution guidelines).
- Do not delete the user's archives or database; archive writes stay atomic and come before any deletion from the database.
