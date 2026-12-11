# Willpower

Willpower is a macOS app that blocks distracting websites. Add sites to a blocklist and click **Activate Now** to block them. Or create an allowlist to permit only the sites you need and block every other site.

You can also schedule blocks, keep separate lists for different contexts, and set visit-count triggers that start a block after you visit a site too many times.

Willpower is free and open source. It is inspired by [SelfControl](https://github.com/SelfControlApp/selfcontrol).

Willpower still has bugs on newer macOS versions. Send them through the [bug report form](https://willpowerapp.com/bug-report).

## Install Willpower

1. Download the DMG from the [latest release](https://github.com/raviriley/Willpower/releases/latest).
2. Open the DMG and drag Willpower to your Applications folder.

Willpower runs on macOS 14 and later.

<img width="1112" height="827" alt="Screenshot 2026-01-06 at 6 52 58 PM" src="https://github.com/user-attachments/assets/de445452-e6f1-4f42-80c2-e030717eb235" />

To build from source, see [DEVELOPMENT.md](DEVELOPMENT.md).

## Features

- **Blocklists.** Block distracting sites. Pick from presets or create your own.
- **Allowlists.** Allow only the sites you need and block all other web traffic.
- **Schedules.** Start a blocklist or allowlist at set times on the weekdays you choose.
- **Visit-count triggers.** Willpower reads the active tab URL in Safari, Google Chrome, Chromium, Brave Browser, Arc, Ardia, Microsoft Edge, and Firefox. Firefox has limited AppleScript support, so visits in Firefox may not count. Allow Willpower to control your browser when macOS asks for Automation permission.
- **Blocks that outlast the app.** A helper that runs as root enforces each block, so a block keeps running after you quit Willpower or restart your Mac. You cannot stop a locked block from the app before it ends.

<!-- The browser list mirrors BrowserMonitor.Browser. Regenerate it with:
	grep -E 'case [a-z]+ = "' WillpowerKit/Sources/WillpowerKit/BrowserMonitor.swift -->

## Known limitations

- Blocking `youtube.com` can stop Google apps such as Google Meet and Google Docs from working, because Google often routes sign-in requests through YouTube's servers.
- Proxies and VPNs can bypass blocks. Willpower disables iCloud Private Relay while a block runs, because Safari would otherwise bypass it.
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

1. In Willpower, choose **Quit Completely** from the app menu.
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
	```

## License

This project is licensed under the GNU General Public License v3.0.
This software is provided "as is", without warranty. See the `LICENSE` file for the full text.
