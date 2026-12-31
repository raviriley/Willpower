# Willpower

Willpower blocks distracting websites and apps on your Mac and iPhone, and makes it hard to give in. Add sites and apps to a blocklist and click **Activate Now** to block them. Or turn on allowlists in Settings to permit only the sites you need and block every other site.

You can also schedule blocks, keep separate lists for different contexts, set visit-count triggers that start a block after you visit a site too many times, and sync it all between your devices.

Willpower is free and open source. It is inspired by [SelfControl](https://github.com/SelfControlApp/selfcontrol).

Willpower still has bugs on newer macOS versions. Send them through the [bug report form](https://willpowerapp.com/bug-report).

## Install Willpower

1. Download the DMG from the [latest release](https://github.com/raviriley/Willpower/releases/latest).
2. Open the DMG and drag Willpower to your Applications folder.
3. For the iPhone and iPad app, [join the beta on TestFlight](https://testflight.apple.com/join/V8akWhZ3). It is not on the App Store yet.

Willpower runs on macOS 14 and later. The iPhone and iPad app needs iOS 18 or later.

<img width="1112" height="827" alt="Screenshot 2026-01-06 at 6 52 58 PM" src="https://github.com/user-attachments/assets/de445452-e6f1-4f42-80c2-e030717eb235" />

To build from source, see [DEVELOPMENT.md](DEVELOPMENT.md).

## Features

- **Blocklists.** Block distracting sites and apps, such as games. Start from a template or an empty list, then review what it will do before you save it. To delete a list, press and hold for 20 seconds.
- **Keywords and adult sites.** Block any page with a word in its address or title, and block adult sites with one switch.
- **Allowlists.** Allow only the sites you need and block all other web traffic. They are off until you turn them on in Settings, because on a Mac they also stop apps from using the web. When several run at once, the sites on all of them are allowed. Sites you add to a running list open right away. With Strict Mode on, they stay blocked until the block ends. While a locked one runs, other lists cannot open sites you add to them later. A running blocklist always wins.
- **Schedules.** Start a blocklist or allowlist at set times on the weekdays you choose.
- **Visit-count triggers.** Willpower reads the active tab URL in Safari, Google Chrome, Chromium, Brave Browser, Arc, Ardia, Microsoft Edge, and Firefox. Firefox has limited AppleScript support, so visits in Firefox may not count. Allow Willpower to control your browser when macOS asks for Automation permission.
- **Blocks that outlast the app.** A helper that runs as root enforces each block, so a block keeps running after you quit Willpower or restart your Mac. You cannot stop a locked block from the app before it ends. Changing the clock or time zone does not end it either.
- **Commitment.** Pick a wait from an hour to a year. You then have to wait that long to remove something from a blocklist, turn off a schedule, or turn off Commitment. You can block more right away.
- **Emergency unlock.** Off by default. If you turn it on before a block, you can end one locked block a week early. You first wait 30 minutes, or as long as you set. With sync on, it ends the block on all your devices.
- **Sync.** Share lists, schedules, triggers, and running blocks with your other devices through your private iCloud storage. A block starts on every device unless you limit it to one, and only an emergency unlock can end another device's locked block.

<!-- The browser list mirrors BrowserMonitor.Browser. Regenerate it with:
	grep -E 'case [a-z]+ = "' WillpowerKit/Sources/WillpowerKit/BrowserMonitor.swift -->

## Known limitations

- Proxies and VPNs can bypass site blocks. Willpower still catches blocked pages in browsers you let it control, and it disables iCloud Private Relay while a block runs. Add a VPN app to your blocklist to close this gap.
- Keywords work only in the browsers listed under visit-count triggers, and only after you let Willpower control them.
- YouTube and other Google sites are blocked by name, because Google serves them from the same addresses as Docs, Meet, and sign-in. A browser with its own DNS server set can still open them unless you let Willpower control it.
- On an iPhone, anyone who can open Settings can turn off Willpower's Screen Time access, which ends its blocks. iOS gives apps no way to prevent this by themselves. When it happens, your other devices show a warning, and your Mac reminds you every day. **Settings** > **Make It Harder to Turn Off** in the iPhone app explains two ways to prevent it:
	- On iOS 26.4 or later, have someone you trust set the Screen Time passcode and turn on Content & Privacy Restrictions.
	- Add a Shortcuts automation that brings you back to Willpower when you open Settings during a locked block. Settings still shows for a moment, so this is weaker.
- On an iPhone or iPad, you may not be able to sign in to a Google account while you block youtube.com, because iOS also blocks the YouTube address that Google sign-in uses.
- On an iPhone or iPad, blocking a website does not block its app until you choose the app once under **Settings** > **Apps for Websites**. After that, every block of the website covers the app too, including blocks that a trigger on your Mac starts. iOS does not let Willpower find the app by itself.
- An iPhone blocks at most 50 websites at a time. Keywords and visit counting work only on a Mac, and you pick apps on each device.
- An administrator can end any block by stopping the helper and removing Willpower's entries from `/etc/hosts` and its PF rules. [Uninstall Willpower](#uninstall-willpower) lists the commands.

## Uninstall Willpower

Willpower's helper writes these system files:

- A block of entries in `/etc/hosts` between `## WILLPOWER-START` and `## WILLPOWER-END`.
- The PF anchor file `/etc/pf.anchors/com.willpower`.
- Three lines at the end of `/etc/pf.conf`, after a blank line: `# Willpower blocking rules`, `anchor "com.willpower"`, and `load anchor "com.willpower" from "/etc/pf.anchors/com.willpower"`.
- `/etc/pf.conf.willpower.backup`, a copy of `/etc/pf.conf` from before the helper first changed it.
- The folder `/Library/Application Support/Willpower`.
- The lock file `/tmp/willpower_hosts.lock`, left by versions before 1.0.12.

The helper runs from inside `Willpower.app`. After you delete the app, nothing removes these files, and any blocked sites stay blocked. These steps end every running block.

1. In Willpower, choose **Quit Completely** from the app menu. If a block needs Willpower, it opens again until you finish the next step.
2. Unregister the helper. Open **System Settings** > **General** > **Login Items**, and turn off **Willpower** under **Allow in the Background**.
3. Check that the helper stopped. When it is off, this command reports that it cannot find the service.

	```sh
	sudo launchctl print system/raviriley.WillpowerDaemon
	```

4. Move Willpower from Applications to the Trash.
5. Remove the hosts entries and clear the DNS cache.

	```sh
	sudo sed -i '' '/^## WILLPOWER-START$/,/^## WILLPOWER-END$/d' /etc/hosts
	sudo dscacheutil -flushcache
	sudo killall -HUP mDNSResponder
	```

6. Clear the PF anchor and remove the Willpower lines from `/etc/pf.conf`.

	```sh
	sudo pfctl -a com.willpower -F all
	sudo sed -i '' -e '/^$/{$!N;/^\n# Willpower blocking rules$/d;P;D;}' -e '/^# Willpower blocking rules$/d' -e '/^anchor "com.willpower"$/d' -e '\#^load anchor "com.willpower" from "/etc/pf.anchors/com.willpower"$#d' /etc/pf.conf
	sudo pfctl -f /etc/pf.conf
	```

	Do not copy the backup over `/etc/pf.conf`. The backup holds the file as it was when Willpower first changed it, so it loses any change other software made since then.

7. Delete the remaining files.

	```sh
	sudo rm -f /etc/pf.anchors/com.willpower /etc/pf.conf.willpower.backup /tmp/willpower_hosts.lock
	sudo rm -rf "/Library/Application Support/Willpower"
	```

8. To delete your lists, triggers, and app settings too, run this command.

	```sh
	defaults delete raviriley.Willpower
	rm -rf "$HOME/Library/Application Support/Willpower"
	```

9. To delete what sync stored, open **System Settings**, select your name, and choose **iCloud** > **Storage** > **Willpower**.

## License

This project is licensed under the GNU General Public License v3.0.
This software is provided "as is", without warranty. See the `LICENSE` file for the full text.

The list of adult sites comes from [StevenBlack/hosts](https://github.com/StevenBlack/hosts), under the MIT license.
