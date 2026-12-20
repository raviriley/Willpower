# CLAUDE.md

Instructions for coding agents working in this repository.

Willpower is a macOS website blocker. A SwiftUI app sends lists to a root daemon, and the daemon blocks sites through `/etc/hosts` and PF. Read [ARCHITECTURE.md](ARCHITECTURE.md) before you change how a block starts, ends, or changes. Read [IPC.md](IPC.md) before you change a file or command the app and daemon share.

## Build and test

Follow [DEVELOPMENT.md](DEVELOPMENT.md). In short:

```sh
cd WillpowerKit && swift test
xcodebuild -project Willpower.xcodeproj -scheme Willpower -configuration Debug -derivedDataPath build/dev CODE_SIGNING_ALLOWED=NO build
```

Put new daemon rules in `DaemonCore` and test them in `DaemonCoreTests`. The app and daemon targets have no tests.

## Rules

- Never launch a development build of the app. It shares the bundle ID `raviriley.Willpower`, the preferences, and the IPC folder with the installed app and daemon. It reads and changes the user's lists, sends them to the installed daemon, and reinstalls the daemon from the build when the versions differ.
- Release only with `scripts/github-release.sh <version>`. It builds, signs, notarizes, and creates the DMG. It commits the version bump in `project.pbxproj` and pushes `main`. It writes `appcast.xml` for Sparkle and creates the GitHub release. Then it commits the new download link in `docs/index.html`, pushes `main` again, and fetches the release tag. Before releasing, rename `### Unreleased` in `CHANGELOG.md` to `### <version>`; those bullets are the release notes. Run `scripts/github-release.sh <version> --check` first.

## Build settings

These hold for the `Willpower` target in `Willpower.xcodeproj/project.pbxproj`:

- `ENABLE_APP_SANDBOX = NO`. The app is not sandboxed.
- `SWIFT_VERSION = 6.0` (Swift 6 language mode, with data-race checks), `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` and `SWIFT_APPROACHABLE_CONCURRENCY = YES`. The `WillpowerDaemon` target also builds in Swift 6 mode.
- `ENABLE_HARDENED_RUNTIME = YES`.
- `MACOSX_DEPLOYMENT_TARGET = 14.0`.
- No `ARCHS` setting. The released 1.0.11 app and daemon are arm64 only. Check a build with `lipo -archs Willpower.app/Contents/MacOS/Willpower`.

WillpowerKit uses `swift-tools-version: 6.2`. The app depends on Sparkle for updates.

## Key files

List the source files with `git ls-files '*.swift'`.

- `WillpowerKit/Sources/WillpowerKit/Models.swift`: `BlocklistConfig`, `ActiveBlock`, `WillpowerState`, `DaemonCommand`, `CommandWrapper`.
- `WillpowerKit/Sources/WillpowerKit/DaemonCore.swift`: the daemon's state rules, with no file or system access.
- `WillpowerKit/Sources/WillpowerKit/IPCManager.swift`: the IPC folder, `state.json`, `heartbeat`, and the command queue.
- `WillpowerKit/Sources/WillpowerKit/HostsManager.swift`: the `/etc/hosts` section.
- `WillpowerKit/Sources/WillpowerKit/PacketFilterManager.swift`: the `com.willpower` PF anchor.
- `WillpowerKit/Sources/WillpowerKit/TriggerEvaluator.swift`: schedule windows.
- `WillpowerKit/Sources/WillpowerKit/BrowserMonitor.swift`: active tab polling through AppleScript. The app runs it.
- `WillpowerKit/Sources/WillpowerKit/DaemonHealth.swift`: turns the heartbeat and `SMAppService` status into the helper state the app shows.
- `WillpowerKit/Sources/WillpowerKit/DomainParser.swift`: domain input parsing.
- `WillpowerKit/Sources/WillpowerKit/Logger.swift`: `os_log` loggers.
- `WillpowerDaemon/main.swift`: the daemon loop and command processing.
- `WillpowerKit/Sources/WillpowerKit/FirewallWorker.swift`: applies PF updates on one queue, newest targets first.
- `Willpower/ViewModels/WillpowerViewModel.swift`: app state, local storage, and commands to the daemon.
- `Willpower/DaemonManager.swift`: `SMAppService.daemon` registration.
- `CHANGELOG.md`: release notes.
