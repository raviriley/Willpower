# IPC reference

The app and the daemon exchange JSON and text files in `/Library/Application Support/Willpower/ipc`. `IPCManager` in `WillpowerKit/Sources/WillpowerKit/IPCManager.swift` reads and writes every file. [ARCHITECTURE.md](ARCHITECTURE.md) explains the design.

## Folders

| Path | Mode | Group set by the daemon |
| --- | --- | --- |
| `/Library/Application Support/Willpower` | `0750` | `admin` |
| `/Library/Application Support/Willpower/ipc` | `0770` | `admin` |
| `/Library/Application Support/Willpower/ipc/commands` | `0770` | `admin` |

Whichever process runs first creates the folders. At every start the daemon sets these modes and the group `admin`, GID 80, on all three folders, which also closes folders that daemons before 1.0.0 created with mode `0777`. It sets the group on every file it writes too. With these modes, a user outside the `admin` group cannot open a folder that the daemon created.

## Files

| File | Writer | Reader | Mode | Contents |
| --- | --- | --- | --- | --- |
| `state.json` | Daemon | App | `0640` | `WillpowerState`, written at the end of every loop |
| `state.json.backup` | Daemon | Daemon | `0640` | The previous `state.json`, copied before a configuration change |
| `heartbeat` | Daemon | App | `0640` | Seconds since 1970 as text, written at the start of every loop |
| `commands/<milliseconds>-<UUID>.json` | App | Daemon | `0660` | One `CommandWrapper` |

Each writer writes to a temporary file whose name starts with `.`, sets its mode, and then renames it into place. Readers skip names that start with `.`.

At startup the daemon moves any commands left in the legacy queue file `commands.json` into `commands/`, keeping each command's own timestamp and id, then deletes the file.

## state.json

`state.json` holds one `WillpowerState` with these keys: `blocklists`, `independentTriggers`, `activeBlocks`, `visitRecords`, `lastUpdated`, `daemonVersion`, `dailyResetHour`, and `dailyResetMinute`. Dates are ISO 8601 strings.

If `state.json` does not decode, `IPCManager.loadState` reads `state.json.backup`. In the daemon, it also copies the backup over `state.json`.

The app reads only `activeBlocks`, `visitRecords`, and `daemonVersion`. It treats its own preferences as the source of lists and triggers.

## heartbeat

The app treats the daemon as alive when `heartbeat` is less than 15 seconds old. The daemon writes it every 5 seconds.

## Commands

The app publishes each command as its own file in `commands/`. The file name starts with the time in milliseconds. `IPCManager` makes each name later than the one before, so a name sort gives send order. The daemon reads the files in name order once per loop and deletes each file after it applies the command.

The daemon also deletes these files without applying them:

- A file that does not decode as a `CommandWrapper`.
- A command whose `timestamp` is more than 30 seconds old.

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

`DaemonCommand` in `WillpowerKit/Sources/WillpowerKit/Models.swift` has eight cases. Print them with this command:

```sh
sed -n '/enum DaemonCommand/,/^}/p' WillpowerKit/Sources/WillpowerKit/Models.swift
```

| Case | Values | App sends it when | Daemon does |
| --- | --- | --- | --- |
| `activateBlocklist` | `blocklistId`, `trigger`, `isLocked` | You start a list | Starts a block for the list. Ignored if the list does not exist, has no domains, or has a locked block that has not ended. A locked request without an end time is ignored too. |
| `extendBlock` | `blocklistId`, `until` | You extend a running list | Moves the end later for a timed block still in daemon state, even if its old end passed before processing. Keeps its copied settings; ignored if no timed block remains or `until` is not later. |
| `deactivateBlocklist` | `blocklistId` | You stop a list | Ends the list's block. Rejected while the block is locked and has not ended. |
| `updateBlocklists` | `[BlocklistConfig]` | Any list changes, and when the heartbeat turns fresh if this account has saved lists or triggers | Replaces all lists and updates running blocks by the rules in [ARCHITECTURE.md](ARCHITECTURE.md#rules-for-changing-a-running-block). |
| `updateIndependentTriggers` | `[IndependentTrigger]` | Any trigger changes, and when the heartbeat turns fresh if this account has saved lists or triggers | Replaces all visit-count triggers. |
| `deleteIndependentTrigger` | `triggerId` | You delete a trigger | Removes that trigger. |
| `reportVisit` | `patternId`, `url` | `BrowserMonitor` matches a URL pattern | Adds one visit to the pattern's count. |
| `updateDailyResetTime` | `hour`, `minute` | You change the reset time, and when the heartbeat turns fresh if this account saved a reset time, lists, or triggers | Sets the daily visit count reset time. Clamps `hour` to 0 through 23 and `minute` to 0 through 59. |
