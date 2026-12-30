# Build Willpower from source

These steps build the Mac app, the helper daemon, and the iPhone app without code signing, and run the WillpowerKit tests. For how the pieces fit together, read [ARCHITECTURE.md](ARCHITECTURE.md). For the files the app and daemon exchange, read [IPC.md](IPC.md).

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

	The tests live in `WillpowerKit/Tests/WillpowerKitTests`. They cover the state rules in `DaemonCore`, Commitment, emergency unlock, the trusted clock, sync merging, app blocking, the hosts and PF rules, the iPhone's schedule planning, helper health, domain parsing, the command queue, and URL patterns. The app, daemon, and extension targets have no tests. Neither does `CloudSync`, which needs a real iCloud account.

## Build the app

The `Willpower` target signs with a Developer ID certificate from team `NJ2SQLUU4U`. Without that certificate, a signed build fails, so turn signing off.

1. From the repository root, build the `Willpower` scheme. It also builds `WillpowerDaemon` and copies it into the app.

	```sh
	xcodebuild -project Willpower.xcodeproj -scheme Willpower -configuration Debug -derivedDataPath build/dev CODE_SIGNING_ALLOWED=NO build
	```

2. Find the app at `build/dev/Build/Products/Debug/Willpower.app`. The daemon is at `Contents/MacOS/WillpowerDaemon` inside it.

Do not open the built app on a Mac that has Willpower installed. The development build has the same bundle ID, `raviriley.Willpower`, as the released app. It reads and writes the same preferences and the same IPC folder as the installed helper. When its version differs from the running helper's, it tries to reinstall the helper from its own bundle.

## Build the iPhone app

1. From the repository root, build the `WillpowerMobile` scheme for the simulator. It also builds the two extensions.

	```sh
	xcodebuild -project Willpower.xcodeproj -scheme WillpowerMobile -destination 'generic/platform=iOS Simulator' -derivedDataPath build/ios CODE_SIGNING_ALLOWED=NO build
	```

2. Install it on a booted simulator and open it with made-up data.

	```sh
	xcrun simctl install booted build/ios/Build/Products/Debug-iphonesimulator/WillpowerMobile.app
	xcrun simctl launch booted raviriley.Willpower.mobile -demo
	```

	The simulator has no Screen Time, so nothing is blocked there. Add `-screen <name>` to open one screen; `WillpowerMobile/Demo.swift` lists the names. The names that start with `store-` show the lists for the [App Store screenshots](#make-the-app-store-screenshots).

	To try the **Return to Willpower** action in Shortcuts, build for a booted simulator with `CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM=` instead of `CODE_SIGNING_ALLOWED=NO`. Shortcuts cannot use actions from an unsigned build. The simulator saves an automation for an opened app but never runs it, so test that on an iPhone.

To block anything, run the app on a real device. Select your own team in Xcode. The Family Controls capability works on your own devices without approval from Apple.

## Change the rules

The state rules live in `WillpowerKit/Sources/WillpowerKit/DaemonCore.swift` and the files it calls, such as `Commitment.swift` and `EmergencyUnlock.swift`. The Mac daemon and the iPhone app run the same ones. `WillpowerDaemon/main.swift` runs the Mac's loop and does the file and system work: IPC, `/etc/hosts`, PF, and closing apps.

1. Change the function in `DaemonCore.swift`. The functions take the current time as an argument, and a calendar where they need one.
2. Add a test to `WillpowerKit/Tests/WillpowerKitTests/DaemonCoreTests.swift` at a fixed date.
3. Run `swift test` in `WillpowerKit`.

## Publish a release

First rename the `### Unreleased` section of `CHANGELOG.md` to `### <version>` and merge that change. Its bullets become the release notes in Sparkle's update window and on the GitHub release, and `--check` fails without them. You can group the bullets under `####` headings and use `[text](https://...)` links; keep each bullet on one line. Then run `scripts/github-release.sh <version>`. The script updates `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in `project.pbxproj`; both the app and daemon Info.plists use those values. It builds, signs, notarizes, and publishes the release. It needs the maintainer's Developer ID certificate and the `willpower-notary` notary profile.

### Set up iCloud sync for releases

macOS opens an app that uses iCloud only if it contains a provisioning profile that allows it. This is done for the maintainer's team: the profile is in `signing/` and expires in 2044. To replace it, or to use another team, go to the [Apple developer portal](https://developer.apple.com/account/resources):

1. Register the iCloud container `iCloud.raviriley.Willpower`.
2. Register the Mac App ID `raviriley.Willpower` with the iCloud (CloudKit) and Push Notifications capabilities, and assign the container.
3. Create a **Developer ID** provisioning profile for that App ID and the Developer ID certificate.
4. Save it as `signing/Willpower.provisionprofile` and commit it. Profiles are not secret; every copy of the app contains it.

`scripts/github-release.sh` stops if the profile is missing, expired, or for another app. To release without sync, set `WILLPOWER_WITHOUT_ICLOUD=1`.

Released apps use CloudKit's production environment. The record type `Item` is in `signing/CloudKit.ckdb` and is deployed to production. If you add a field, import the changed file into the development environment in the [CloudKit Console](https://icloud.developer.apple.com), then choose **Deploy Schema Changes** before you release. Until then, released apps cannot save records with the new field. CloudKit never deletes a record type or field from production, so check the schema first.

## Publish the iPhone app

Steps 1 to 3 are done for the maintainer's team. The app is called "Willpower: App & Site Blocker" in App Store Connect, because "Willpower" was taken.

1. Register the App IDs `raviriley.Willpower.mobile`, `raviriley.Willpower.mobile.monitor`, and `raviriley.Willpower.mobile.shield`, and the App Group `group.raviriley.Willpower`.
2. Request the [Family Controls (Distribution)](https://developer.apple.com/contact/request/family-controls-distribution) entitlement for each of the three App IDs. TestFlight and the App Store need it. Only the Account Holder can ask, and Apple reviews each request.
3. Create the app in App Store Connect with the bundle ID `raviriley.Willpower.mobile`.
4. Sign in under **Xcode** > **Settings** > **Accounts**, then run `scripts/testflight.sh <version>`. It archives the app and uploads it to TestFlight.

### Set up asc

The scripts and commands below use [asc](https://github.com/rorkai/App-Store-Connect-CLI), a command-line tool for App Store Connect.

1. Run `brew install asc`.
2. In App Store Connect, open **Users and Access** > **Integrations** and create a team key with the App Manager role. Download it. Apple lets you download it only once.
3. Save it as the profile `willpower`. If you use asc for other teams, run `asc auth switch --name <profile>` afterwards, because asc makes the new profile the default.

	```sh
	asc auth login --name willpower --key-id <key ID> --issuer-id <issuer ID> --private-key <path to the .p8 file>
	```

### Change the App Store text

The name, subtitle, description, keywords, promotional text, web addresses, and review notes are in `appstore/metadata`, with one file for each text. The folders and file names are the ones fastlane uses.

1. Edit a file.
2. Run the sync script.

	```sh
	scripts/appstore-sync.sh
	```

3. Commit the changes in `appstore`, including `last-synced.txt`.

The script reads App Store Connect before it sends anything, so it never overwrites an edit made on the website:

| The text changed | What the script does |
|---|---|
| Only in the file | Sends it to App Store Connect. |
| Only on the website | Copies it into the file. |
| In both places, on different lines | Merges both changes into the file and sends the result. |
| In both places, on the same lines | Writes both texts into the file between conflict markers, sends nothing, and exits with 1. Fix the file and run the script again. |

To see the differences without changing anything, run `scripts/appstore-sync.sh --check`. It exits with 1 if there are any, unless they are all edits that wait for the next version.

Apple locks every text except the promotional text while a version is in review or on sale. Until you create the next version in App Store Connect, the script says that your edit waits.

`last-synced.txt` holds the ID of the version and a git hash of each text as App Store Connect had it after the last run. The script uses them to tell which side changed.

These stay out of the repository, so change them on App Store Connect:

- The name, phone number, and email address of the review contact, because the repository is public.
- What's New, because you write it for each version.
- The category, age rating, price, countries, and privacy answers.

### Make the App Store screenshots

1. Run the script. It opens the demo screens in two simulators and puts each one on a page with a caption. It needs the iPhone 17 Pro Max and 13-inch iPad Pro (M5) simulators.

	```sh
	scripts/appstore-screenshots.sh
	```

2. Look at the images in `build/appstore/screenshots`. Git ignores them, because the script can make them again and App Store Connect keeps the ones in use.
3. Upload them. `--replace` deletes the screenshots the version has now. Add `--dry-run` to see what would change.

	```sh
	asc --profile willpower screenshots upload --app 6852046860 --version <version> --path build/appstore/screenshots/iphone --device-type IPHONE_69 --replace
	asc --profile willpower screenshots upload --app 6852046860 --version <version> --path build/appstore/screenshots/ipad --device-type IPAD_PRO_3GEN_129 --replace
	```

The captions and their order are in `scripts/appstore-screenshots.swift`. The lists on the screens are in `WillpowerMobile/Demo.swift`.
