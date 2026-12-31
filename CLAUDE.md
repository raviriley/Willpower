# CLAUDE.md

Instructions for coding agents working in this repository.

Willpower blocks websites and apps on a Mac and an iPhone. On the Mac, a SwiftUI app sends lists to a root daemon, which blocks sites through `/etc/hosts` and PF and closes blocked apps. On the iPhone, an app and two extensions block through Screen Time. Both run the rules in WillpowerKit. Read [ARCHITECTURE.md](ARCHITECTURE.md) before you change how a block starts, ends, or changes. Read [IPC.md](IPC.md) before you change a file or command the app and daemon share.

## Build and test

Follow [DEVELOPMENT.md](DEVELOPMENT.md). In short:

```sh
cd WillpowerKit && swift test
xcodebuild -project Willpower.xcodeproj -scheme Willpower -configuration Debug -derivedDataPath build/dev CODE_SIGNING_ALLOWED=NO build
xcodebuild -project Willpower.xcodeproj -scheme WillpowerMobile -destination 'generic/platform=iOS Simulator' -derivedDataPath build/ios CODE_SIGNING_ALLOWED=NO build
```

Put new rules in WillpowerKit, where the Mac and the iPhone share them, and test them in `WillpowerKitTests`. The app, daemon, and extension targets have no tests.

A rule that starts, ends, or changes a block takes `now` as an argument, and callers pass trusted time. Never compare a block's times with `Date()`, because the user can change the clock. Any new setting that can make a block weaker must go through `Commitment`.

## Rules

- Never launch a development build of the Mac app. It shares the bundle ID `raviriley.Willpower`, the preferences, and the IPC folder with the installed app and daemon. It reads and changes the user's lists, sends them to the installed daemon, and reinstalls the daemon from the build when the versions differ.
- Release only with `scripts/github-release.sh <version>`. It builds, signs, notarizes, and creates the DMG. It commits the version bump in `project.pbxproj` and pushes `main`. It writes `appcast.xml` for Sparkle and creates the GitHub release. Then it commits the new download link in `docs/index.html`, pushes `main` again, and fetches the release tag. Before releasing, rename `### Unreleased` in `CHANGELOG.md` to `### <version>`; those bullets are the release notes. Run `scripts/github-release.sh <version> --check` first.
- Release the iPhone app only when the user asks. Follow [the release-ios skill](.agents/skills/release-ios/SKILL.md). Its last step submits the version to Apple.
- To change the App Store text, edit a file in `appstore/metadata` and open a pull request. Do not send it from a branch. `scripts/appstore-sync.sh --check` shows how the files and the App Store differ.

## Build settings

These hold for the `Willpower` (Mac) target in `Willpower.xcodeproj/project.pbxproj`:

- `ENABLE_APP_SANDBOX = NO`. The app is not sandboxed.
- `SWIFT_VERSION = 6.0` (Swift 6 language mode, with data-race checks), `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` and `SWIFT_APPROACHABLE_CONCURRENCY = YES`. The `WillpowerDaemon` target also builds in Swift 6 mode.
- `ENABLE_HARDENED_RUNTIME = YES`.
- `MACOSX_DEPLOYMENT_TARGET = 14.0`.
- No `ARCHS` setting. The released 1.0.11 app and daemon are arm64 only. Check a build with `lipo -archs Willpower.app/Contents/MacOS/Willpower`.

WillpowerKit uses `swift-tools-version: 6.2`. The Mac app depends on Sparkle for updates.

The iPhone targets are `WillpowerMobile`, `WillpowerMonitor`, and `WillpowerShield`, with `IPHONEOS_DEPLOYMENT_TARGET = 18.0`. `WillpowerMobileShared/` is compiled into all three. `WillpowerMobile` also compiles some views from `Willpower/`; a membership exception set in the project lists them, so those files must build on iOS.

iCloud needs `signing/Willpower.provisionprofile`. See [DEVELOPMENT.md](DEVELOPMENT.md#set-up-icloud-sync-for-releases).

## Key files

List the source files with `git ls-files '*.swift'`.

- `WillpowerKit/Sources/WillpowerKit/Models.swift`: `BlocklistConfig`, `ActiveBlock`, `WillpowerState`, `DaemonCommand`, `CommandWrapper`.
- `WillpowerKit/Sources/WillpowerKit/DaemonCore.swift`: the daemon's state rules, with no file or system access.
- `WillpowerKit/Sources/WillpowerKit/Commitment.swift`: the waiting period for changes that weaken the setup.
- `WillpowerKit/Sources/WillpowerKit/EmergencyUnlock.swift`: the slow way out of a locked block.
- `WillpowerKit/Sources/WillpowerKit/TrustedClock.swift`: time the user cannot change.
- `WillpowerKit/Sources/WillpowerKit/EnforcementTargets.swift`: what running blocks enforce, and `SiteCatalog` with facts about YouTube, Google, and subdomains.
- `WillpowerKit/Sources/WillpowerKit/AppBlocking.swift`: finds and closes blocked Mac apps.
- `WillpowerKit/Sources/WillpowerKit/AppKeeper.swift`: reopens the app when a block needs it.
- `WillpowerKit/Sources/WillpowerKit/TabRules.swift`: which browser tabs a block covers.
- `WillpowerKit/Sources/WillpowerKit/BlockPage.swift`: the address of the page a blocked tab shows, with the reason and the website to go back to. `Willpower/Resources/blocked.html` reads it.
- `WillpowerKit/Sources/WillpowerKit/SyncLedger.swift`: what to sync and how to merge it. `Sources/WillpowerSync/CloudSync.swift` moves it through CloudKit.
- `WillpowerKit/Sources/WillpowerKit/WakePlanner.swift` and `DeviceAppRules.swift`: the iPhone's wake times and per-device apps.
- `WillpowerKit/Sources/WillpowerKit/SiteApps.swift`: which app belongs to a website. Its URL schemes must match `LSApplicationQueriesSchemes` in `WillpowerMobile/Info.plist`.
- `WillpowerKit/Sources/WillpowerKit/IPCManager.swift`: the IPC folder, `state.json`, `heartbeat`, and the command queue.
- `WillpowerKit/Sources/WillpowerKit/HostsManager.swift`: the `/etc/hosts` section.
- `WillpowerKit/Sources/WillpowerKit/PacketFilterManager.swift`: the `com.willpower` PF anchor.
- `WillpowerKit/Sources/WillpowerKit/TriggerEvaluator.swift`: schedule windows.
- `WillpowerKit/Sources/WillpowerKit/ScheduleDraft.swift`: the rules of the schedule editor. `Willpower/Views/Schedules/ScheduleEditorView.swift` shows it on the Mac and the iPhone.
- `WillpowerKit/Sources/WillpowerKit/EditDraft.swift`: unsaved changes to a list or trigger, and what saving them would lock. Only the Mac uses it. `Willpower/Views/Components/EditorSheet.swift` is the frame of the sheets that edit them.
- `WillpowerKit/Sources/WillpowerKit/BrowserMonitor.swift`: active tab polling and redirects through AppleScript. The app runs it.
- `WillpowerKit/Sources/WillpowerKit/BrowserStatus.swift`: whether each browser is open and allowed, and the last answer macOS gave for a closed one.
- `WillpowerKit/Sources/WillpowerKit/DaemonHealth.swift`: turns the heartbeat and `SMAppService` status into the helper state the app shows.
- `WillpowerKit/Sources/WillpowerKit/DomainParser.swift`: domain input parsing.
- `WillpowerKit/Sources/WillpowerKit/Logger.swift`: `os_log` loggers.
- `WillpowerDaemon/main.swift`: the daemon loop and command processing.
- `WillpowerKit/Sources/WillpowerKit/FirewallWorker.swift`: applies PF updates on one queue, newest targets first.
- `Willpower/ViewModels/WillpowerViewModel.swift`: app state, local storage, and commands to the daemon.
- `Willpower/Views/Lists/ListReview.swift`, `Willpower/Views/Components/HoldToDelete.swift`, and `Willpower/Views/Settings/AllowlistSettings.swift`: the review, the delete hold, and the allowlist disclaimer. The iPhone app compiles them too.
- `Willpower/Views/Components/WaitPicker.swift`: the menu of waits for Commitment and emergency unlock, and the sheet for a custom one. The iPhone app compiles it too. Its limits and parsing are in `WillpowerKit/Sources/WillpowerKit/WaitEntry.swift`.
- `Willpower/AppEnforcer.swift`: warns before blocked apps close.
- `WillpowerMobile/PhoneModel.swift`: the iPhone app's state and commands.
- `WillpowerMobile/Views/HomeView.swift`: the iPhone's main screen, with running blocks, every list, and the way to Settings.
- `WillpowerMobile/Views/SiteAppsView.swift`: the app of each website, and the offer on Home. `AppGuideView.swift` asks for the apps one at a time, with the rules in `WillpowerKit/Sources/WillpowerKit/AppGuide.swift`.
- `Willpower/Views/Components/Haptic.swift`: what each button on the iPhone feels like. Every new button there needs one. Switches and wheel pickers play their own.
- `Willpower/Views/Components/StatusBadge.swift`: what each status color means on the Mac and the iPhone. Use `ActiveBlock.statusColor` for a running block.
- `WillpowerMobile/ReturnToWillpowerIntent.swift`: the Shortcuts action that leaves Settings during a locked block. `Views/HardeningGuide.swift` explains its setup.
- `WillpowerMobileShared/PhoneStore.swift` and `PhoneEnforcer.swift`: the iPhone's saved state and Screen Time settings.
- `Willpower/DaemonManager.swift`: `SMAppService.daemon` registration.
- `CHANGELOG.md`: release notes.
