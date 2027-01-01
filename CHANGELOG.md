# Willpower - Changelog

## Releases

### Unreleased

#### New
- You can change how long Emergency Unlock makes you wait. Settings shows the wait when Emergency Unlock is on. Pick one from the menu, or choose Custom and enter up to 1,440 minutes. The default is still 30 minutes, and None removes the wait. While Commitment is on or a locked block runs, a shorter wait does not count right away
- Commitment can last any number of hours or days, up to 365 days. Choose Custom in its menu. If you use sync, update Willpower on every device first, because older versions stop at a week

#### Changed
- On a Mac, changes to a list or trigger count only when you click Save. Before, each edit counted right away, so a website added by mistake stayed blocked until a locked block ended
- If a list is locked, its editor names what you can't undo before the lock ends. If you already have too many visits for a trigger's new limit, its editor says that a block starts when you save
- Status colors mean the same thing on every screen. Green is active, orange is a warning, red is blocked or locked, and gray is inactive. Before, a running block could be orange, green, red, or blue

#### Fixed
- After you set a Mac's clock back, sync keeps checking for changes every two minutes. Before, it could stop checking until the clock caught up
- After you set a Mac's clock back, Willpower notices when its background helper is not running
- A trigger that blocks several websites shows as one block on the Mac's Status page and on the iPhone's main screen. Before, each website had its own
- On a Mac, a running website block no longer blocks some of the servers that iCloud Drive, sync, and sign-in use
- With iCloud Private Relay on, Safari could still load a blocked website. Now a website block always turns Private Relay off on the Mac, and so does a list that blocks only adult websites. If Safari is using Private Relay when a block starts, its pages can stop loading for about 10 seconds

### 2.0.0

#### New
- Block Mac apps, such as games and launchers. Open apps get a minute to save before they close
- An app for iPhone and iPad blocks apps and websites with Screen Time. [Get the beta on TestFlight](https://testflight.apple.com/join/V8akWhZ3)
- Sync lists, schedules, triggers, and running blocks with your other devices through your private iCloud storage
- Commitment makes you wait before you can remove something from a blocklist, turn off a schedule, or turn off Commitment. Pick a wait from an hour to a week. You can block more right away
- Block pages by keyword on a Mac, and block adult websites with one switch
- Emergency unlock ends one locked block a week early, after a 30-minute wait. It is off by default. With sync on, it ends the block on all your devices
- Templates include apps. On a Mac, Social Media adds the apps you have for its websites, and Gaming adds every game and launcher it finds. On an iPhone or iPad, Willpower asks you to pick them
- On an iPhone or iPad, a blocked website can block its app too. Choose each app once, when Willpower asks or under Settings > Apps for Websites
- In browsers Willpower can control, a blocked page says why it is blocked, and the tab goes back to the website when the block ends

#### Changed
- Creating a list ends with a review of what it will do. Nothing is saved or blocked until you click the checkmark
- Deleting a list takes a 20-second press and hold, and then a confirmation. Reset All Data takes the same hold
- Allowlists are off by default. Turn them on in Settings. Allowlists you already have keep working
- Strict Mode for allowlists replaces "Allow sites I add during a block right away". You can turn it on during a block, but turning it off waits until the block ends. Your lists keep the setting they have
- On a Mac, a new or edited schedule counts only when you click Save. You can pick any minute, or turn a schedule off
- A running blocklist always wins over an allowlist. On an iPhone, blocking scholar.google.com also closes google.com on an allowlist, because iOS cannot open one without the other
- Blocks also cover common subdomains such as old.reddit.com, sister websites such as youtu.be, and blocked pages opened through a VPN in browsers Willpower can control
- Blocking YouTube also blocks YouTube Kids and YouTube's other video player addresses

#### Fixed
- On a Mac, blocking YouTube no longer breaks Google sign-in, Docs, Meet, and other Google services
- Changing the clock or time zone no longer ends a block or skips a schedule
- While a locked allowlist runs, a new allowlist, or websites you add to another one, cannot open anything until the lock ends
- Starting a list unlocked just before a visit limit no longer avoids the locked block
- The first visit to a new trigger's website counts
- The helper puts its /etc/hosts entries and firewall rules back when something removes them during a block
- Browser Access in Settings says "Not Allowed" only when a browser needs your permission
- The window no longer freezes while macOS asks whether an app may control a browser, and a browser that stops responding no longer holds up the others
- A new trigger starts with a name instead of an error message
- On macOS 26, the duration slider no longer has a black line under it

### 1.1.0
- You can extend a running block, locked ones included, from its list
- Willpower can notify you when a schedule or visit trigger starts a block and when a block's time runs out. Turn it on in Settings
- Settings shows which browsers Willpower can read tabs from, with a link to fix any you have denied
- Back-to-back or overlapping schedules on one list no longer leave its sites unblocked for a few seconds at the handoff
- The background helper ignores list entries that are not plain host names

### 1.0.13
- Updates use Sparkle 2.11.0, which fixes several security issues in how updates are installed
- The update window lists what changed in the new version
- Schedules show 24-hour times when 24-hour time is on in System Settings, like the rest of the app
- Reopening Willpower from the Dock or pressing ⌘N no longer opens a second window
- The ⌘Q menu item is now called Hide Window, which is what it does
- Visit counting starts when Willpower launches instead of when its window first appears

### 1.0.12
- Lines you add to /etc/hosts after Willpower's section are no longer joined to the line above when the helper rewrites the section
- A stray Willpower marker in /etc/hosts no longer crashes the helper
- The helper no longer uses a lock file in /tmp that another user could hold to stall it
- A site whose address lookup times out is looked up again, so it does not stay out of the firewall rules
- A change the helper cannot clear from its queue no longer stops later changes from reaching it
- The helper closes the world-writable folders that versions before 1.0.0 created
- Settings and the menu bar no longer count expired blocks, and an allowlist block reads "Allowing only N domains"
- A block the helper never confirms disappears after 35 seconds with a message, instead of staying on screen until its end time
- A daily reset time you saved is sent again when the helper comes back, even if you have no lists or triggers
- Background helper installation errors show the right message
- A failed Launch at Login change no longer flips the toggle back and forth
- A visit-count trigger that starts an allowlist now starts it as an allowlist, not a blocklist
- Editing or deleting lists no longer ends a locked block early
- Deleting your last list or last trigger now reaches the helper
- Sites removed from a running allowlist lose access at once
- Allowlists have a setting that decides whether sites added during a block are allowed at once or after the block ends
- When an allowlist whose last site was removed ends, web access comes back
- A slow DNS lookup or a stuck system command no longer stalls the helper
- The app asks you to reinstall the helper when it is registered but not responding
- Several changes made in quick succession all reach the helper
- The Activate button is off for an empty blocklist, as it already was for an empty allowlist
- The app explains why an edit was not saved, such as an empty name or no days selected
- A trigger shows as active when it started a list
- The app sends its lists and triggers again when the helper comes back after being stopped
- An associated domain that is not a valid domain is rejected for a regex URL pattern
- Importing a backup keeps each trigger linked to the list it starts, and import or export errors are shown
- Onboarding offers Retry Installation and Set up later when the helper cannot be installed
- A schedule's "Currently active" label updates when its window opens or closes
- An invalid regular expression in a trigger is rejected with a message
- A manual block lasts exactly the whole minutes shown
- The Update Available badge no longer turns on and off while a release is published
- Active Blocks on the Status page counts only blocks that have not expired
- A list with no sites never starts a block, from Activate, a schedule, or a trigger
- When two triggers start the same list, only the trigger that started a block shows as active
- If saved lists or triggers can't be loaded, Willpower refuses edits instead of sending a partial set to the helper
- Importing a backup with two lists of the same name and kind keeps both

### 1.0.11
- Make "Update Available" sidebar indicator clickable to trigger Sparkle update
- Add "Check for Updates" button to Settings
- Replace About menu item with navigation to Settings page

### 1.0.10
- Fix daemon reinstall UX with retry logic and progress feedback
- Add bug report form and link in app settings

### 1.0.9
- Show update-available indicator in sidebar (yellow "Update Available" state)
- Check GitHub releases as fallback for Sparkle update detection
- Re-check for updates each time app comes to foreground (throttled to every 5 minutes)

### 1.0.8
- Sync daemon version with app version (was stuck at 1.0.6)
- Release script now updates daemon version automatically

### 1.0.7
- Move daemon status indicator to sidebar footer
- Improve liquid glass toolbar appearance
- Fix appcast generation using stale data from previous releases
- Fix bugs

### 1.0.6
- Add configurable daily visit counter reset
- Add allow list support

### 1.0.5
- Update menu bar icon to match app icon

### 1.0.4
- Add "How it Works" section for triggers
- Improve "Blocking Status" in settings

### 1.0.3
- Show end time next to countdown timers (e.g., "05:30 (until 3:45 PM)")

### 1.0.2
- Fix error message persisting in onboarding after daemon is successfully running

### 1.0.1
- Shorten daemon status text in indicator

### 1.0.0
- Initial release
