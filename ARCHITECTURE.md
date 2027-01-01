# How Willpower works

On a Mac, Willpower splits into a user app and a root daemon because only root can edit `/etc/hosts` and load PF rules, and only a process in the user's session can read browser tabs. On an iPhone, an app and two extensions run the same rules through Screen Time. This page explains both, how a block starts and ends, the rules for changing one, and how devices sync. [IPC.md](IPC.md) lists the files the Mac app and daemon exchange.

## The parts on a Mac

`Willpower.app` is the SwiftUI app. It runs as the user and owns the configuration. It stores lists, triggers, and the daily reset time in its preferences under keys that start with `willpower.local.`. It sends that configuration to the daemon. The daemon's copy replaces it only when the user undoes a change that waits. It also runs the two parts of enforcement that need the user's session. `BrowserMonitor` reads the active tab with AppleScript, reports visits that match a trigger, and sends blocked tabs to a local page. `AppEnforcer` warns before a blocked app closes.

The app is not sandboxed: its build sets `ENABLE_APP_SANDBOX = NO`. It writes command files into `/Library/Application Support/Willpower/ipc`, which the sandbox does not allow, and it sends Apple Events to browsers.

`WillpowerDaemon` is a command-line tool inside the app at `Contents/MacOS/WillpowerDaemon`. The app registers it with `SMAppService.daemon` using `Contents/Library/LaunchDaemons/raviriley.WillpowerDaemon.plist`. launchd runs it as root, starts it at boot, and restarts it if it exits. The daemon has no access to the user's GUI session, so it cannot run the AppleScript that `BrowserMonitor` needs.

`WillpowerKit` is a Swift package that every target links. The state rules live in `DaemonCore`, as static functions that take a state and the current time and compute a new state. They read and write no files, so tests can run them at fixed dates. `WillpowerDaemon/main.swift` keeps the loop and the system work. The package's second product, `WillpowerSync`, holds the CloudKit code. It is separate so the daemon and the iPhone extensions do not load CloudKit.

The two processes talk through files, not an App Group container. macOS attaches a `macl` access label to the App Group container that blocks the root daemon from reading it.

## The daemon loop

Every 5 seconds the daemon runs these steps:

1. Work out the trusted time. Every rule below uses it instead of the system clock.
2. Write the current time to `heartbeat`.
3. Read each command file in name order, apply it with `DaemonCore.apply`, and delete it. A command more than 30 seconds away from the system clock, in the past or the future, is deleted without being applied. If a file cannot be deleted, later loops skip it and retry the delete, so one stuck file cannot stop the queue.
4. Apply waiting changes whose time has come, and drop emergency requests that lapsed.
5. Reset visit counts once the daily reset time passes.
6. Start blocks for active schedule windows and for visit counts that reached their limit.
7. Remove expired blocks.
8. Apply the blocks to `/etc/hosts`, PF, and running apps.
9. Open the app if a running block needs it.
10. Write `state.json`. After a configuration change, copy the old state to `state.json.backup` first.

Steps 4 to 7 are `DaemonCore.tick`, which the iPhone runs too.

While the helper runs, the app reads `state.json` every 2 seconds. It takes active blocks, waiting changes, visit counts, and the daemon version from it. While running, the app can post opt-in block start and expiry notifications; the root daemon cannot post them in the user's session.

## Trusted time

The user can change the system clock and time zone, so neither may end a block. `TrustedClock` counts from the kernel's uptime counter, which nobody can set and which runs during sleep. The state keeps the last trusted time, the uptime it was taken at, and the boot it belongs to.

- **Same boot.** Trusted time moves with the uptime counter. It follows the system clock only while the two are within a minute, and slowly, to absorb hardware drift.
- **After a restart.** Nothing on the Mac proves how long it was off. Trusted time continues from its last value until `NetworkClock` reads the time from an HTTPS response. The sites it asks cannot be blocked. That correction also moves the end of every block and wait that started while the time was uncertain, except scheduled blocks, which the next pass starts again with the right end.
- **Time zone.** Schedules follow a new time zone at once if the system found it by itself, and the user could not have picked it. After a change by hand, both time zones count for a day, or for the Commitment period if that is longer. No system API says who made a change. So the change counts as the system's only if the time zone was automatic at the readings before and after it. The daemon reads that setting from `com.apple.timezone.auto`. On an iPhone it is known only while Willpower itself keeps the time automatic, which it does as long as a schedule is on.

When the system clock or time zone disagrees with trusted time, a schedule starts if either reading says it should. A block ends only by trusted time. `state.clockOffset` holds the difference, so the app shows the right countdown.

The app's own timers, such as the two-minute sync refresh, count elapsed time with `ContinuousClock`. With `Date()`, setting the clock back an hour would stop them for an hour. Trusted time would not fix that, because `clockOffset` is wrong until the helper's next loop.

## How a block starts

A block starts in one of three ways.

- **Manual activation.** The app refuses unless the helper is running. It shows the new block at once, so the UI does not wait up to 5 seconds for the daemon. Then it queues `activateBlocklist` with the chosen duration and lock setting. If the daemon has not confirmed the block within 35 seconds, the command has expired, so the app removes the block and says the helper did not start it.
- **Schedule.** When a list's schedule window is active and the list has no running block, the daemon starts a locked block that ends with the window. If one schedule ends while another is active, the next window copies the list as it is at the handoff in the same loop pass, keeping the block ID so the sites stay blocked without a false end notification.
- **Visit count.** `BrowserMonitor` checks the active tab of each running browser every second. It reports a match at most once every 30 seconds per pattern. While Commitment holds back a change to a trigger, the app keeps watching the pages of the trigger in force. `DaemonCore.patternsToWatch` decides that. When the visits for a trigger's patterns reach its limit, the daemon starts a locked block for the trigger's duration and resets the counts. The block covers either one domain or a whole list, depending on the pattern's action.

A block that starts from a list copies the list's domains, apps, keywords, adult site setting, mode, and Strict Mode. The daemon ignores a start request for a list that already has a locked block that has not ended. It also ignores a locked start request with no end time, because nothing could ever remove that block. It also never starts a block from a list that blocks nothing, whether you start it, a schedule starts it, or a trigger starts it. A block that a visit trigger starts records that trigger's id, so the app shows it under that trigger only.

## How the daemon enforces blocks

`DaemonCore.enforcementTargets` turns the running blocks into domain sets, keywords, and app identifiers. Blocked domains come from blocklists. Allowed domains come from allowlists. The helper skips any domain that is not a plain host name. A running blocklist always wins over an allowlist, also for a subdomain or sister site of a blocked one, an address that contains a blocked keyword, or a known adult site.

When several allowlists run, a site on any of them is allowed. But making or editing an allowlist must not open a site that a locked one keeps closed. So when an allowlist is locked, the block records what every allowlist holds at that moment, in `allowlistLock`. An allowlist that starts later opens only the sites it had then. One that already ran follows its own Strict Mode. The app says before the start how many sites stay closed.

The hosts layer stops name lookups. `HostsManager` rewrites the section between `## WILLPOWER-START` and `## WILLPOWER-END` in `/etc/hosts`. Each name points at `127.0.0.1`, `0.0.0.0`, `::1`, and `::`. Then it clears the DNS cache. `/etc/hosts` has no wildcards, so `SiteCatalog` adds the `www.` form, known subdomains such as `old.reddit.com`, and sister sites such as `x.com` for `twitter.com`. A list that blocks adult sites adds the names in `Willpower/Resources/adult-domains.txt`. The daemon keeps its own copy of that file, because the user can edit or delete the one in the app. It takes a new copy only when the version of Willpower changes. The daemon checks `/etc/hosts` in every loop and writes it again if someone edited its section. It removes the old section line by line and keeps every other line. A START marker with no END after it loses only its own line.

The PF layer stops connections to addresses a browser already has cached. `PacketFilterManager` looks up each domain and its `www.` form with `dig @8.8.8.8`, which skips `/etc/hosts`. It writes rules to `/etc/pf.anchors/com.willpower`. If `/etc/pf.conf` lacks the anchor, it adds three lines at the end. Before that first change, it saves the old file as `/etc/pf.conf.willpower.backup` unless a backup already exists. Then it runs `pfctl -E -f /etc/pf.conf -F states`. The rules always pass DNS, DHCP, loopback, and private network traffic. They block the addresses of blocked domains. While an allowlist runs, they pass the allowed domains and a fixed list of Apple service domains, and they block all other traffic to ports 80 and 443.

DNS lookups can be slow, so `FirewallWorker` runs PF updates on their own queue, and the loop does not wait for them. Lookups run in parallel. When new targets arrive during an update, the worker applies the newest ones as soon as that update finishes. A failed update is retried with the same targets at most once a minute, because each update flushes the connection table. A lookup that times out also counts as a failure: the worker applies the rules it could resolve and retries later. A retry that produces the same rules does not reload PF. Every 15 seconds the worker checks that PF is on and still holds the rules, and loads them again if not.

The app layer closes apps. `AppBlockWorker` looks at the running processes every second. It ends each one whose bundle or code signature identifier is blocked, and everything that process started, so a game launcher cannot leave its game running. It asks first and forces the second time. The daemon and the app each run a worker, so stopping one is not enough. `AppBlocking.protectedApps` lists the apps macOS needs, which cannot be blocked. A process counts as one of them only if it runs from `/System`, because any app can claim the Finder's identifier. When a block starts, open apps get 60 seconds: `AppEnforcer` shows a notice and asks them to quit 15 seconds before the end.

The tab layer sees what the others cannot: subdomains nobody listed, keywords, and pages loaded through a VPN or proxy. `TabRules` checks the active tab of each browser every second, and `BrowserMonitor` sends a match to `blocked.html` inside the app. It works only in browsers the user lets Willpower control. A block with only sites never causes the permission question, because the other layers cover it. macOS reports the permission only while a browser is open, so `BrowserAccessMemory` keeps the last answer and Settings can show it for a closed browser. A locked block with keywords needs this layer, so the daemon opens the app again if it stays closed for 15 seconds. `AppKeeper` decides that.

### iCloud Private Relay

With Private Relay on, Safari sends its lookups and connections through Apple's servers, so neither `/etc/hosts` nor the PF rules see which site it opens. Every block with websites therefore turns the relay off. The hosts file blocks the relay's names, `mask.icloud.com` and `mask-h2.icloud.com`, and macOS then connects directly. These names get only `0.0.0.0` and `::`. macOS also sends some of its own lookups through the relay, and at a loopback address it waits up to 10 seconds before it gives up. Apple [names the same two](https://developer.apple.com/icloud/prepare-your-network-for-icloud-private-relay/) for networks that do not allow the relay.

Blocking a name does not end a connection Safari already has. A lookup returns only some of the relay's addresses, so blocking the ones it returns can miss the one Safari uses. The PF rules therefore cut connections to all the address ranges the relay answers from, in the way the next section describes. iCloud Drive and sign-in answer from the same ranges and connect again at once. The daemon writes the hosts file before it loads the PF rules, so Safari cannot reach the relay again in between. If the hosts file or the DNS cache cannot be updated, the daemon tries again in every loop. When that works, it loads the PF rules again, to cut a connection Safari opened in the meantime.

If Safari is using the relay when a block starts, its pages stop loading for about 11 seconds. The PF rules refuse each packet, and macOS passes the refusal to the socket at once. Apple's networking library ignores it on an open QUIC connection. Safari only leaves the connection when several of its keep-alive packets get no answer, and then it connects directly. The wait is in Apple's library, not in the PF rules.

`mask-api.icloud.com` stays open. It carries no website traffic, and it shares its addresses with iCloud Drive, CloudKit, and sign-in.

### YouTube and other Google sites

Google answers for YouTube, Docs, Meet, and sign-in from one pool of addresses, and it signs people in through `accounts.youtube.com`. Blocking the addresses of `youtube.com` therefore breaks all of them, while YouTube keeps working from the addresses that were not blocked. So Google sites are blocked by name only, and on a Mac never `accounts.youtube.com`.

Blocking a name does not end a connection a browser already has. For Google's address ranges, the PF rules refuse TCP packets that do not open a connection, and refuse QUIC. An open YouTube tab has to connect again, and then the lookup fails. Docs and Meet reconnect at once.

On an allowlist that permits a Google site, the PF rules cannot tell YouTube apart, so the hosts file blocks YouTube unless the list allows it too.

## How a block ends

A block with an end time ends when the daemon's loop passes that time. The daemon removes the block, rewrites `/etc/hosts` without its domains, and rewrites the PF rules. When nothing is left to enforce, the anchor file is emptied.

Tabs on `blocked.html` then go back to their websites. `BlockPage` puts the reason and the blocked address after the "#" in the page's address, so nothing has to remember them. The app waits until the daemon's state no longer lists the block, because the daemon saves it after it rewrites `/etc/hosts`. Three seconds later, `BrowserMonitor.returnTabs` looks at every tab in the browsers Willpower may control. If no running block covers the website, it adds `&ended` to the address of the page. The page then opens the website in its own place in the history, so the back button does not lead to the block page. This also happens once when the app starts.

A browser may be closed when the block ends, or a tab may already show another page. So the block page also tries its website when someone returns to it or reloads it. If the website is still blocked, the tab layer sends it to the block page again.

You can stop an unlocked block from the app at any time. The daemon rejects a stop request for a locked block that has not ended, and the app refuses to send one.

### Emergency unlock

A locked block has one early way out, and it is slow on purpose. You ask for it, wait with the block still on, and then confirm within 10 minutes. The wait is 30 minutes unless the user picks another one, from none to 24 hours. A request keeps the wait it started with. A request that nobody confirms lapses and costs nothing. One unlock works per week. After an unlock, the list's schedule stays quiet until the block would have ended, but for a day at most.

With sync on, the unlock ends the block on every device and uses up the week for all of them. It travels as a `BlockRelease`. Each device ends its copy of the block, blocks on the same list that ran before the unlock, and the same schedule. Four blocks stay: one that was limited to another device, any block on a device where emergency unlock is off, any block on a device whose wait is longer than the user waited, and any block on a device that already counted an unlock this week. Otherwise, changing the settings elsewhere or keeping a device offline would be a way around the limits.

Emergency unlock is off until the user turns it on in Settings. Turning it on or shortening its wait while a locked block runs takes effect after that block ends, even if you extend the block in the meantime. A longer wait counts at once. `EmergencyUnlock` and `Commitment.keepExitClosed` hold these rules.

## Rules for changing a running block

A locked block exists to hold you to a decision you made earlier. So a change to a list never loosens a running locked block beyond what the list allowed when the block started. `DaemonCoreTests.swift` covers the daemon side of each rule below.

- Extending a timed block still in daemon state only moves its end later, even if its old end passed before the command was processed. Commands run before expired blocks are removed in each loop. The block keeps its copied domains, mode, addition setting, lock, reason, and start time.
- A running block keeps the mode it copied at the start. Turning on **Strict Mode** for its allowlist counts at once. Turning it off waits until the block ends. The setting is saved as `allowsAdditionsDuringBlock`, its name in 1.x.
- On a blocklist, sites, apps, and keywords you add are blocked at once. Ones you remove stay blocked until the block ends. The app hides the delete button for those that the running block copied.
- On an allowlist, sites you remove lose access at once. Sites you add become reachable at once, unless the block is strict. A strict block ignores them.
- When a list is deleted, its unlocked or ended blocks end. A locked block keeps running with the domains it copied until its end time. The app also refuses to delete a list with a running locked block.
- Blocks that a visit-count trigger started for a single domain belong to no list, so list changes do not affect them.

## Creating and deleting lists

A new list is a draft that only the sheet holds. The user fills it in, and then `ListReview` says in plain sentences what it will do. The checkmark saves it. Until then the draft is not stored, sent to the daemon, or synced, so nothing on it can start blocking. `ScheduleDraft` holds changes to a schedule until the user saves them, and the editor says how long the list would be locked if the hours include now.

On the Mac, a list or trigger is edited in a sheet too. `EditDraft` holds the changes until the user clicks **Save**, because a block that is running takes over an addition at once and a lock keeps it. Sync can change the list while the sheet is open, so a save writes only what the user changed. Before the user saves, the sheet warns about what cannot be undone. `WillpowerState.lockedEdit` names what a locked list would hold and until when. For a trigger, the sheet says when today's visits already reach the new limit. On the iPhone, changes to a saved list still apply at once.

`HoldToDeleteButton` asks for a 20-second hold before the app asks whether to delete a list. **Reset All Data** on the Mac uses the same button. The hold is only in the app. The daemon does not know about it, so it does not replace Commitment. On iPhone, Core Haptics plays one 20-second rumble that grows stronger. A trackpad only has taps of one strength, so on the Mac they come closer together. Every other button on the iPhone plays a short `Haptic` that says what happened, and iOS turns those off with System Haptics.

Allowlists are off until the user turns them on in Settings and reads `AllowlistDisclaimer`. The setting only hides the ways to create one. Allowlists that exist keep working while it is off, so it weakens nothing in either direction and skips Commitment. It syncs with the other settings, so the user reads the disclaimer on one device only.

## Commitment

Commitment is a waiting period from an hour to 365 days. It is off until the user picks one. `WaitPicker` offers common waits and asks for any other one with `WaitEntry`, which holds the limits. The picker for the emergency unlock's wait is the same view. A typed wait counts only after the user clicks **Set**, because a longer Commitment applies at once and cannot be taken back sooner than it lasts. While it is on, a change that makes any list, schedule, trigger, or setting weaker waits for that long. A change that makes one stricter applies at once.

`Commitment.submit` compares what the user asked for with what is in force. It enforces the stricter of the two and stores the request in `state.pendingChanges`, which `DaemonCore.tick` applies when its time comes. The app shows what was asked for, plus the waiting changes, and each one can be undone. Asking for the same or a stricter change again keeps the original time. Asking for a weaker one starts the wait over.

A shorter Commitment, or none, is itself a weaker setting, so it waits the current period. A change that arrives from another device goes through the same rules.

Version 2.0.0 limits Commitment to a week and does not know the emergency unlock's wait. If it syncs with a newer version, it asks every device for a week when a longer Commitment arrives, and that change waits like any other. `SyncedSettings.emergencyUnlockWait` is nil in settings it wrote, and each device then keeps its own wait.

## Helper health

`DaemonHealth.derive` decides what setup the app asks for. A heartbeat within 15 seconds of the system clock means the helper is running. Otherwise the `SMAppService` status decides.

- If the helper is not registered, the app offers to install it.
- If the helper needs approval, the app asks you to turn it on in **System Settings** > **General** > **Login Items**.
- If the helper is registered but its heartbeat is stale, the app offers to reinstall it.

At launch, the app shows onboarding the first time and the helper setup sheet whenever the helper is not running. When the heartbeat turns fresh after being stale, the app sends its lists, triggers, and daily reset time again if this account has saved lists or triggers. If it saved only a reset time, it sends that alone. An account with nothing saved sends nothing, so a new account on the same Mac does not replace the lists the daemon has. Commands sent while the helper was down expire after 30 seconds, so the helper may have missed changes.

Once per launch, the app compares `daemonVersion` in `state.json` with its own version. If they differ, it reinstalls the helper. The daemon reads `daemonVersion` from the embedded Info.plist, which uses the project's `MARKETING_VERSION`.

## The iPhone app

iOS has no hosts file and no daemon. Apps block through Screen Time, which three targets share:

- `WillpowerMobile` is the app. `PhoneModel` holds its state.
- `WillpowerMonitor` is a Device Activity extension. iOS runs it when a schedule starts and when a block or wait ends, whether or not the app is open.
- `WillpowerShield` supplies the text on the screen iOS shows over a blocked app.

`PhoneStore` keeps one file in the App Group container. Every change locks it, runs `DaemonCore.apply` and `DaemonCore.tick`, and saves, so the iPhone follows the same rules as the Mac. `PhoneEnforcer` then turns the running blocks into `ManagedSettingsStore` settings. `WakePlanner` picks the times iOS has to wake the monitor. iOS watches at most 20 stretches of time, so 16 different schedule times fit and 4 stay free for ends. The app says so when a user has more.

Some things differ from the Mac:

- Screen Time hands out opaque tokens for apps, which mean nothing on another device. `DeviceAppRules` keeps them per list, outside the synced list, under the same rules for running blocks and Commitment.
- Blocking a website does not block its app, and a block from a visit trigger on a Mac belongs to no list whose apps the user could pick. So the user picks the app for a website once, under **Settings** > **Apps for Websites**. `DeviceAppRules.sites` keeps that choice. Every running blocklist or trigger block that covers the website then holds the app too, wherever it started. Allowlists leave apps open. The choice follows the rules of a list: adding an app counts at once, also in a locked block, and removing one waits for Commitment and never opens a running block. `SiteCatalog.app(for:)` knows the names of common apps, and gives sister sites such as `twitter.com` and `x.com` one entry.
- Home offers each installed app once. `canOpenURL` tells whether an app is installed. Apple deprecated it in iOS 27, where it still works, and builds with that SDK may declare 25 URL schemes. A list with picked apps is left out, because nobody can tell whether the app is one of them.
- iOS never tells which app the user picked. `AppGuideView` shows a bar above Apple's picker that asks for one app at a time, and `AppGuide` gives whatever is ticked next to the website it asked about. Apple's picker reports each tick, but it ignores a selection the app sets while it is open. So to take a tick back, the guide replaces the picker with a new, empty one. It also opens empty, because developers report that a picker opened with a selection can hand back other tokens for the same apps.
- On a Mac, a template adds installed apps by itself: `InstalledApps` finds them, and `AppBlocking.isApp` matches their names. On an iPhone, a template cannot choose apps. It opens the guide for the apps of its websites that have none yet, and saves them with the list. The Gaming template asks for the Games category instead. Three other ways were tried or read up on in December 2026:
  - `FamilyActivityData` (iOS 26.4) lists the installed apps and the categories with their tokens. Apple gives it to customers only in the EU, with an Apple Account from there. A build from Xcode gets it anywhere, so a test on your own iPhone proves nothing about the App Store version. It also makes the permission screen say that the app sees every website the user visits. Only one app can have it, and when the user gives it to another app, the first one loses its Screen Time access.
  - `blockedApplications` takes bundle IDs without the picker. It hides the app instead of showing the shield, and holds 50 apps. Developers report App Review rejections for hiding apps, and icons that lose their place on iOS 27.0.
  - A saved token does not work on another device. The Games token differed between two simulators.
- Apple's app picker also offers websites, and no option hides them. The app leaves them out and asks the user to add them by name. It cannot read their names, so it could not sync them. Websites that a list saved before this rule are still blocked.
- A category also shields the websites Apple puts in it, with their subdomains. Entertainment contains `accounts.youtube.com`, so blocking that category interrupts Google sign-in. An exception needs a token for that website, and only the picker hands those out.
- The Screen Time web filter holds 50 entries and drops the filter when given more. The app uses the first 50 and tells the user. Entries the filter already holds come first, so adding sites during a block never opens one it blocks. `PhoneData.webFilter` remembers them. Then come sites the user listed, websites picked with Screen Time, and sister sites.
- The web filter covers subdomains and ignores `www.`, so blocking `youtube.com` also blocks `accounts.youtube.com`, and an exception does not open it again. Google sign-in passes through that address, so it may fail until the block ends. Naming YouTube's other subdomains and paths instead does not work. It leaves the desktop home page open, and search and videos play from it, because YouTube changes pages in place and iOS checks an address only when a page loads.
- When a block starts, Safari reloads its open pages, so a blocked website closes even while someone is on it. When a block ends, the page that says the website is blocked stays until it is reloaded.
- Adult sites are blocked by Apple's own filter instead of the list the Mac uses. That filter cannot run beside an allowlist, so while both run, the app removes the sites on the Mac's list from the allowlist.
- Allowing a site also opens its subdomains, and iOS ignores blocked sites while an allowlist runs. So when a running blocklist covers a subdomain of an allowed site, the iPhone keeps the whole allowed site closed. The Mac closes only the subdomain.
- Visit limits and Mac apps do nothing on an iPhone. Keywords only keep an allowlist from opening a site whose address contains one. The app keeps all of them in the list for the Mac.
- During a locked block, iOS refuses to delete apps. With Commitment on, it also does so between blocks, unless the user turns off **Prevent App Uninstall**. iOS can protect all apps or none.
- During a locked block, with Commitment on, or while a schedule is on, iOS keeps the date, time, and time zone automatic.

iOS lets anyone who can open Settings turn off an app's Screen Time access, and no app can prevent that by itself. When it happens, the app reports `isProtected: false`. The other devices show a warning, and a Mac also sends a notification at once and then every day. `ProtectionAlerts` decides when.

`HardeningGuide` explains the two things a user can do about it:

- **A Screen Time passcode someone else keeps.** From iOS 26.4 on, iOS asks for it before it turns off an app's access, but only with Content & Privacy Restrictions on. No API says whether either is set.
- **A Shortcuts automation** that runs `ReturnToWillpowerIntent` when Settings opens. During a locked block it opens Willpower. An app cannot create an automation, and the trigger is a whole app, not a page in it. `shortcuts://create-automation` opens the right screen, but Apple does not document it.

## Sync

Sync is off until the user turns it on. `CloudSync` moves items through the user's private iCloud database with `CKSyncEngine`, and their contents are encrypted fields. An item is a list, a visit trigger, a block, an emergency unlock, the settings, or a device. After its first fetch, `CKSyncEngine` contacts iCloud only when a push notification arrives. So `CloudSync.refresh` also asks iCloud for changes itself: every two minutes on the Mac, and when the iPhone app opens or iOS runs its background refresh. `SyncLedger` decides what to send and how to merge, without any CloudKit, so `SyncLedgerTests` covers it.

- **Lists, triggers, and settings.** The newest edit wins. The Mac records its own changes once a second, and also right before it merges changes from iCloud. Otherwise, an older copy from iCloud could undo a change made a moment earlier. A deleted item leaves a marker, so an old copy cannot bring it back. The first settings a device sends never replace the settings of the others. When two devices both changed their settings before sync was on, the longer Commitment wins, and then the one without emergency unlock. A joining device keeps its reset time while the others still have the default one.
- **After a launch.** The local lists may be gone or come from an old backup. So nothing counts as deleted then, and only newer edits replace what the ledger holds.
- **Blocks.** The stricter version wins: the later end, and locked over unlocked. A block that someone stopped or unlocked never comes back. A block that ran out does, if another device extended it before it heard of the end. A block marked **This Mac Only** or **This Device Only** is not shared. Neither are scheduled blocks, because each device runs the schedules itself.
- **Stopping.** Ending an unlocked block ends it everywhere. So does deleting its list, once any Commitment wait is over. Only an [emergency unlock](#emergency-unlock) ends another device's locked block.

What arrives goes through the same commands as a local change, so Commitment and the rules for running blocks apply to it. Settings apply first, so a deletion that arrives together with a new Commitment waits too. While the Mac's daemon is not running, settings and blocks cannot apply. The app then sends no settings of its own, and applies what it missed when the daemon is back.

A Mac app outside the App Store can use iCloud only with a Developer ID provisioning profile. macOS refuses to open an app that claims iCloud without one. `scripts/codesign.sh` adds the claim only when the profile is there, and `CloudSync.isSupportedByBuild` turns the setting off in builds without it.
