# IPC reference

The app and the daemon exchange JSON and text files in `/Library/Application Support/Willpower/ipc`. `IPCManager` in `WillpowerKit/Sources/WillpowerKit/IPCManager.swift` reads and writes every file. [ARCHITECTURE.md](ARCHITECTURE.md) explains the design.

## Folders

| Path | Mode | Group set by the daemon |
| --- | --- | --- |
| `/Library/Application Support/Willpower` | `0750` | `admin` |
| `/Library/Application Support/Willpower/ipc` | `0770` | `admin` |
| `/Library/Application Support/Willpower/ipc/commands` | `0770` | `admin` |
| `/Library/Application Support/Willpower/private` | `0700` | None. Only root can open it. |

Whichever process runs first creates the folders. At every start the daemon sets these modes and the group `admin`, GID 80, on the first three folders, which also closes folders that daemons before 1.0.0 created with mode `0777`. It sets the group on every file it writes too. With these modes, a user outside the `admin` group cannot open a folder that the daemon created. If `commands` is a link instead of a folder, the daemon deletes the link and creates the folder again.

## Files

| File | Writer | Reader | Mode | Contents |
| --- | --- | --- | --- | --- |
| `state.json` | Daemon | App | `0640` | `WillpowerState`, written at the end of every loop |
| `../private/adult-domains.txt` | Daemon | Daemon | `0644` | The daemon's own copy of the adult site list, replaced when the version of Willpower changes |
| `../private/state.json` | Daemon | Daemon | `0600` | The daemon's own copy of `state.json` |
| `state.json.backup` | Daemon | Daemon | `0640` | The previous state, copied from `../private/state.json` before a configuration change |
| `heartbeat` | Daemon | App | `0640` | Seconds since 1970 as text, written at the start of every loop |
| `commands/<milliseconds>-<UUID>.json` | App | Daemon | `0660` | One `CommandWrapper` |

Each writer writes to a temporary file whose name starts with `.`, sets its mode, and then renames it into place. Readers skip names that start with `.`.

At startup the daemon moves any commands left in the legacy queue file `commands.json` into `commands/`, keeping each command's own timestamp and id, then deletes the file.

## state.json

`state.json` holds one `WillpowerState` with these keys: `blocklists`, `independentTriggers`, `activeBlocks`, `visitRecords`, `lastUpdated`, `daemonVersion`, `dailyResetHour`, and `dailyResetMinute`. Dates are ISO 8601 strings.

Version 2.0 added these keys, and a file without them still loads:

| Key | Contents |
| --- | --- |
| `commitmentDelay` | Seconds a weaker change waits. 0 means Commitment is off. |
| `pendingChanges` | Changes that wait, each with `target`, `requestedAt`, and `appliesAt` |
| `emergencyUnlockEnabled` | Whether emergency unlock can be used. Off by default. |
| `emergencyUnlockWait` | Seconds an emergency unlock takes to open, from 0 to 86,400. 1,800 when missing. Added after 2.0.0. |
| `allowlistsEnabled` | Whether the user can create allowlists. Off by default. |
| `emergencyRequest` | The open request, with `blockId`, `requestedAt`, `opensAt`, and `closesAt` |
| `emergencyUnlocks` | When unlocks were used in the last week, on any synced device |
| `releases` | Blocks ended by an emergency unlock, each with `releasedAt`, `until`, `isLocalOnly`, and `waited`, the seconds between asking and confirming. Their lists' schedules stay quiet until `until`, and sync does not bring back a block of the list that started before `releasedAt`. |
| `preventsAppDeletion` | Used on iPhone only |
| `clock` | The last trusted time, the uptime and boot it was taken at, and the time zone schedules follow |
| `clockOffset` | Seconds from the system clock to trusted time |
| `listsWithDeviceApps` | Used on iPhone only |

A locked allowlist in `activeBlocks` also has `allowlistLock`: the allowlist blocks that ran when it was locked, and the sites each allowlist had then.

An administrator account can replace files in the `ipc` folder without a password. So the daemon loads its own copy from `private` at startup, and reads `ipc/state.json` only when that copy is missing or does not decode. It is missing once, after an update from 1.x.

If `ipc/state.json` does not decode, `IPCManager.loadState` reads `state.json.backup`. In the daemon, it also copies the backup over `state.json`.

The app reads the running blocks, visit records, waiting changes, protection settings, clock offset, and `daemonVersion`. It treats its own preferences as the source of lists and triggers.

## heartbeat

The app treats the daemon as alive when `heartbeat` is within 15 seconds of the system clock. The daemon writes it every 5 seconds. After the clock goes back, the last heartbeat is in the future, so the app waits for the next one.

## Commands

The app publishes each command as its own file in `commands/`. The file name starts with the time in milliseconds. `IPCManager` makes each name later than the one before, so a name sort gives send order. The daemon reads the files in name order once per loop and deletes each file after it applies the command.

The daemon also deletes these files without applying them:

- A file that does not decode as a `CommandWrapper`.
- A command whose `timestamp` is more than 30 seconds away from the system clock. A time in the future means the clock went back after the app sent the command.

A command file holds a `CommandWrapper`:

```json
{
	"command" : {
		"deactivateBlocklist" : {
			"blocklistId" : "0A0B0C0D-0000-4000-8000-000000000002"
		}
	},
	"id" : "6F1C2B4E-0000-4000-8000-000000000001",
	"timestamp" : "2025-12-10T08:00:00Z"
}
```

`command` uses Swift's synthesized `Codable` form of `DaemonCommand`. The key is the case name. Labeled values keep their labels. An unlabeled value is stored under `_0`.

## Command list

`DaemonCommand` in `WillpowerKit/Sources/WillpowerKit/Models.swift` has 18 cases. Print them with this command:

```sh
sed -n '/enum DaemonCommand/,/^}/p' WillpowerKit/Sources/WillpowerKit/Models.swift
```

| Case | Values | App sends it when | Daemon does |
| --- | --- | --- | --- |
| `activateBlocklist` | `blocklistId`, `trigger`, `isLocked`, `isLocalOnly` (optional) | You start a list | Starts a block for the list. Ignored if the list does not exist, blocks nothing, or has a locked block that has not ended. A locked request without an end time is ignored too. |
| `extendBlock` | `blocklistId`, `until` | You extend a running list | Moves the end later for a timed block still in daemon state, even if its old end passed before processing. Keeps its copied settings; ignored if no timed block remains or `until` is not later. |
| `deactivateBlocklist` | `blocklistId` | You stop a list | Ends the list's block. Rejected while the block is locked and has not ended. |
| `updateBlocklists` | `[BlocklistConfig]` | Any list changes, and when the heartbeat turns fresh if this account has saved lists or triggers | Replaces all lists and updates running blocks by the rules in [ARCHITECTURE.md](ARCHITECTURE.md#rules-for-changing-a-running-block). With Commitment on, weaker parts wait. |
| `updateIndependentTriggers` | `[IndependentTrigger]` | Any trigger changes, and when the heartbeat turns fresh if this account has saved lists or triggers | Replaces all visit-count triggers. With Commitment on, weaker parts wait. |
| `deleteIndependentTrigger` | `triggerId` | You delete a trigger | Removes that trigger, after the wait if Commitment is on. |
| `reportVisit` | `patternId`, `url` | `BrowserMonitor` matches a URL pattern | Adds one visit to the pattern's count. |
| `updateDailyResetTime` | `hour`, `minute` | You change the reset time, and when the heartbeat turns fresh if this account saved a reset time, lists, or triggers | Sets the daily visit count reset time. Clamps `hour` to 0 through 23 and `minute` to 0 through 59. |
| `updateCommitmentDelay` | `seconds` | You change Commitment | Sets a longer wait at once. A shorter one waits the current period. Clamps to 365 days. |
| `setEmergencyUnlockEnabled` | `isEnabled` | You turn emergency unlock on or off | Turns it off at once. Turning it on waits for Commitment and for running locked blocks. |
| `setEmergencyUnlockWait` | `seconds` | You change the emergency unlock's wait, or sync brings the change | Sets a longer wait at once. A shorter one waits for Commitment and for running locked blocks. Clamps to 0 through 86,400. |
| `setAllowlistsEnabled` | `isEnabled` | You turn allowlists on or off in Settings, or sync brings the change | Saves the setting at once. It changes no list and no block. |
| `requestEmergencyUnlock` | `blockId` | You ask for an emergency unlock | Starts the wait in `emergencyUnlockWait`. Ignored if the block is not locked or the week's unlock is used. |
| `confirmEmergencyUnlock` | `blockId` | You confirm it | Ends the block if the wait is over and the 10 minutes to confirm are not. |
| `cancelEmergencyUnlock` | None | You choose **Keep Blocking** | Drops the request. |
| `adoptUnlock` | `BlockRelease` | Sync brings an emergency unlock from another device | Counts it for the week. If emergency unlock is on here, unused this week, and `waited` is at least the wait set here, ends the block and keeps its list's schedule quiet until `until`. The daemon trusts the `waited` of the other device. Without one, it assumes 1,800. |
| `setAppDeletionPrevented` | `isPrevented` | Never. The iPhone app applies it to its own state. | Turns the protection on at once. Turning it off waits for Commitment. |
| `adoptBlock` | `ActiveBlock` | Sync brings a block from another device | Starts the block, or makes the running one longer or locked. Never makes it weaker. |
