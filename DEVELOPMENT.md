# Build Willpower from source

These steps build the app and the helper daemon without code signing and run the WillpowerKit tests. For how the pieces fit together, read [ARCHITECTURE.md](ARCHITECTURE.md). For the files the app and daemon exchange, read [IPC.md](IPC.md).

You need Xcode 26 or later. WillpowerKit declares `swift-tools-version: 6.2`, which needs the Swift 6.2 toolchain from Xcode 26.

## Run the tests

1. Clone the repository.

	```sh
	git clone https://github.com/raviriley/Willpower.git
	cd Willpower
	```

2. Run the WillpowerKit tests.

	```sh
	cd WillpowerKit
	swift test
	```

	The tests live in `WillpowerKit/Tests/WillpowerKitTests`. They cover the daemon's state rules in `DaemonCore`, helper health in `DaemonHealth`, domain parsing, the command queue, bounded process runs, and URL patterns. The app and daemon targets have no tests.

## Build the app

The `Willpower` target signs with a Developer ID certificate from team `NJ2SQLUU4U`. Without that certificate, a signed build fails, so turn signing off.

1. From the repository root, build the `Willpower` scheme. It also builds `WillpowerDaemon` and copies it into the app.

	```sh
	xcodebuild -project Willpower.xcodeproj -scheme Willpower -configuration Debug -derivedDataPath build/dev CODE_SIGNING_ALLOWED=NO build
	```

2. Find the app at `build/dev/Build/Products/Debug/Willpower.app`. The daemon is at `Contents/MacOS/WillpowerDaemon` inside it.

Do not open the built app on a Mac that has Willpower installed. The development build has the same bundle ID, `raviriley.Willpower`, as the released app. It reads and writes the same preferences and the same IPC folder as the installed helper. When its version differs from the running helper's, it tries to reinstall the helper from its own bundle.

## Change the daemon's rules

The daemon's state rules live in `WillpowerKit/Sources/WillpowerKit/DaemonCore.swift`. `WillpowerDaemon/main.swift` runs the loop and does the file and system work: IPC, `/etc/hosts`, and PF.

1. Change the function in `DaemonCore.swift`. The functions take the current time as an argument, and a calendar where they need one.
2. Add a test to `WillpowerKit/Tests/WillpowerKitTests/DaemonCoreTests.swift` at a fixed date.
3. Run `swift test` in `WillpowerKit`.

## Publish a release

First rename the `### Unreleased` section of `CHANGELOG.md` to `### <version>` and merge that change. Its bullets become the release notes in Sparkle's update window and on the GitHub release, and `--check` fails without them. Then run `scripts/github-release.sh <version>`. The script updates `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in `project.pbxproj`; both the app and daemon Info.plists use those values. It builds, signs, notarizes, and publishes the release. It needs the maintainer's Developer ID certificate and the `willpower-notary` notary profile.
