# Willpower

Willpower is a macOS app that gives you the willpower to resist distractions and focus on what matters. Simply add sites to a blocklist and click "Activate Now" to start blocking them. Or flip it around and create an allowlist to permit only the sites you need while blocking everything else.

You can also set up scheduled blocking sessions, create blocklists and allowlists for different contexts, and configure visit-count triggers that automatically restrict access after you've visited a site too many times.

Willpower is free and open source. Inspired by [SelfControl](https://github.com/SelfControlApp/selfcontrol).

It's a bit buggy on newer macOS versions - your feedback and [bug reports](https://willpowerapp.com/bug-report) are welcome!

## Installation

Go to the latest [release](https://github.com/raviriley/Willpower/releases/latest) and download the DMG file. Open the DMG file and drag the Willpower app to your Applications folder.

Compatible with macOS 14 and later.

<img width="1112" height="827" alt="Screenshot 2026-01-06 at 6 52 58 PM" src="https://github.com/user-attachments/assets/de445452-e6f1-4f42-80c2-e030717eb235" />

See [DEVELOPMENT.md](DEVELOPMENT.md) for instructions on building from source and development details.

## Features

- **Blocklists**: Block distracting sites. Pick from presets or create your own.
- **Allowlists**: Allow only the sites you need and block everything else.
- Schedule-based and manual activation of blocklists and allowlists
- Browser URL monitoring for visit-count triggers, including Safari, Chrome, Chromium, Arc, Ardia, Brave, Edge, and Firefox. Allow Willpower to control your browser when macOS prompts for Automation permission.
- Unbreakable blocking: you won't be able to access blocked sites even if you restart your computer or delete the app.

## Known Limitations

- Blocking `youtube.com` can block Google apps like Google Meet, Google Docs, etc. from working, because Google often routes auth requests through YouTube's servers.
- Proxies and VPNs can mess with blocking
  - Willpower disables iCloud Private Relay when blocking sites, otherwise Safari would bypass the blocklist.

## License

This project is licensed under the GNU General Public License v3.0 (GPL-3.0).
This software is provided “as is”, without warranty; see the `LICENSE` file for the full text.
