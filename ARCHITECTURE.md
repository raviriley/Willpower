# How Willpower works

Willpower splits into a user app and a root daemon because only root can edit `/etc/hosts` and load PF rules, and only a process in the user's session can read browser tabs. This page explains that split, how a block starts and ends, and the rules for changing a block while it runs. [IPC.md](IPC.md) lists the files the two processes exchange.

## Three parts

`Willpower.app` is the SwiftUI app. It runs as the user and owns the configuration. It stores lists, triggers, and the daily reset time in its preferences under keys that start with `willpower.local.`. It sends that configuration to the daemon and never reads it back. It also runs `BrowserMonitor`, which reads the active tab URL with AppleScript and reports visits that match a trigger.

The app is not sandboxed: its build sets `ENABLE_APP_SANDBOX = NO`. It writes command files into `/Library/Application Support/Willpower/ipc`, which the sandbox does not allow, and it sends Apple Events to browsers.

`WillpowerDaemon` is a command-line tool inside the app at `Contents/MacOS/WillpowerDaemon`. The app registers it with `SMAppService.daemon` using `Contents/Library/LaunchDaemons/raviriley.WillpowerDaemon.plist`. launchd runs it as root, starts it at boot, and restarts it if it exits. The daemon has no access to the user's GUI session, so it cannot run the AppleScript that `BrowserMonitor` needs.

`WillpowerKit` is a Swift package that both targets link. The daemon's state rules live in `DaemonCore`, as static functions that take a state and the current time and compute a new state. They read and write no files, so `DaemonCoreTests` can run them at fixed dates. `WillpowerDaemon/main.swift` keeps the loop and the system work.

The two processes talk through files, not an App Group container. macOS attaches a `macl` access label to the App Group container that blocks the root daemon from reading it.

## The daemon loop

Every 5 seconds the daemon runs these steps:

1. Write the current time to `heartbeat`.
2. Read each command file in name order, apply it with `DaemonCore.apply`, and delete it. A command older than 30 seconds is deleted without being applied. If a file cannot be deleted, later loops skip it and retry the delete, so one stuck file cannot stop the queue.
3. Reset visit counts once the daily reset time passes.
4. Start blocks for active schedule windows and for visit counts that reached their limit.
5. Remove expired blocks.
6. Apply the blocks to `/etc/hosts` and PF.
7. Write `state.json`. After a configuration change, copy the old file to `state.json.backup` first.

While the helper runs, the app reads `state.json` every 2 seconds. It takes active blocks, visit counts, and the daemon version from it. While running, the app can post opt-in block start and expiry notifications; the root daemon cannot post them in the user's session.

## How a block starts

A block starts in one of three ways.

- **Manual activation.** The app refuses unless the helper is running. It shows the new block at once, so the UI does not wait up to 5 seconds for the daemon. Then it queues `activateBlocklist` with the chosen duration and lock setting. If the daemon has not confirmed the block within 35 seconds, the command has expired, so the app removes the block and says the helper did not start it.
- **Schedule.** When a list's schedule window is active and the list has no running block, the daemon starts a locked block that ends with the window. If one schedule ends while another is active, the next window copies the list as it is at the handoff in the same loop pass, keeping the block ID so the sites stay blocked without a false end notification.
- **Visit count.** `BrowserMonitor` checks the active tab of each running browser every second. It reports a match at most once every 30 seconds per pattern. When the visits for a trigger's patterns reach its limit, the daemon starts a locked block for the trigger's duration and resets the counts. The block covers either one domain or a whole list, depending on the pattern's action.

A block that starts from a list copies the list's domains, its mode, and its allowlist addition setting. The daemon ignores a start request for a list that already has a locked block that has not ended. It also ignores a locked start request with no end time, because nothing could ever remove that block. It also never starts a block from a list with no domains, whether you start it, a schedule starts it, or a trigger starts it. A block that a visit trigger starts records that trigger's id, so the app shows it under that trigger only.

## How the daemon enforces blocks

`DaemonCore.enforcementTargets` turns the running blocks into two domain sets. Blocked domains come from blocklists. Allowed domains come from allowlists. The helper skips any domain that is not a plain host name. A domain in both sets is blocked.

The hosts layer stops name lookups. `HostsManager` rewrites the section between `## WILLPOWER-START` and `## WILLPOWER-END` in `/etc/hosts`. Each domain and its `www.` form point at `127.0.0.1`, `0.0.0.0`, `::1`, and `::`. Then it clears the DNS cache. The daemon rewrites the file only when the blocked set changes. It removes the old section line by line and keeps every other line. A START marker with no END after it loses only its own line.

The PF layer stops connections to addresses a browser already has cached. `PacketFilterManager` looks up each domain and its `www.` form with `dig @8.8.8.8`, which skips `/etc/hosts`. It writes rules to `/etc/pf.anchors/com.willpower`. If `/etc/pf.conf` lacks the anchor, it adds three lines at the end. Before that first change, it saves the old file as `/etc/pf.conf.willpower.backup` unless a backup already exists. Then it runs `pfctl -E -f /etc/pf.conf -F states`. The rules always pass DNS, DHCP, loopback, and private network traffic. They block the addresses of blocked domains and of the iCloud Private Relay servers. While an allowlist runs, they pass the allowed domains and a fixed list of Apple service domains, and they block all other traffic to ports 80 and 443.

DNS lookups can be slow, so `FirewallWorker` runs PF updates on their own queue, and the loop does not wait for them. Lookups run in parallel. When new targets arrive during an update, the worker applies the newest ones as soon as that update finishes. A failed update is retried with the same targets at most once a minute, because each update flushes the connection table. A lookup that times out also counts as a failure: the worker applies the rules it could resolve and retries later. A retry that produces the same rules does not reload PF.

## How a block ends

A block with an end time ends when the daemon's loop passes that time. The daemon removes the block, rewrites `/etc/hosts` without its domains, and rewrites the PF rules. When nothing is left to enforce, the anchor file is emptied.

You can stop an unlocked block from the app at any time. The daemon rejects a stop request for a locked block that has not ended, and the app refuses to send one.

## Rules for changing a running block

A locked block exists to hold you to a decision you made earlier. So a change to a list never loosens a running locked block beyond what the list allowed when the block started. `DaemonCoreTests.swift` covers the daemon side of each rule below.

- Extending a timed block still in daemon state only moves its end later, even if its old end passed before the command was processed. Commands run before expired blocks are removed in each loop. The block keeps its copied domains, mode, addition setting, lock, reason, and start time.
- A running block keeps the mode and allowlist addition setting it copied at the start. The app disables the **Allow sites I add during a block right away** toggle while the list runs.
- On a blocklist, sites you add are blocked at once. Sites you remove stay blocked until the block ends. The app hides the delete button for sites that the running block copied.
- On an allowlist, sites you remove lose access at once. Sites you add become reachable at once only if the list allowed additions when the block started. Otherwise the running block ignores them.
- When a list is deleted, its unlocked or ended blocks end. A locked block keeps running with the domains it copied until its end time. The app also refuses to delete a list with a running locked block.
- Blocks that a visit-count trigger started for a single domain belong to no list, so list changes do not affect them.

## Helper health

`DaemonHealth.derive` decides what setup the app asks for. A heartbeat less than 15 seconds old means the helper is running. Otherwise the `SMAppService` status decides.

- If the helper is not registered, the app offers to install it.
- If the helper needs approval, the app asks you to turn it on in **System Settings** > **General** > **Login Items**.
- If the helper is registered but its heartbeat is stale, the app offers to reinstall it.

At launch, the app shows onboarding the first time and the helper setup sheet whenever the helper is not running. When the heartbeat turns fresh after being stale, the app sends its lists, triggers, and daily reset time again if this account has saved lists or triggers. If it saved only a reset time, it sends that alone. An account with nothing saved sends nothing, so a new account on the same Mac does not replace the lists the daemon has. Commands sent while the helper was down expire after 30 seconds, so the helper may have missed changes.

Once per launch, the app compares `daemonVersion` in `state.json` with its own version. If they differ, it reinstalls the helper. The daemon reads `daemonVersion` from the embedded Info.plist, which uses the project's `MARKETING_VERSION`.
