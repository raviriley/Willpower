# Willpower - Changelog

## Releases

### Unreleased
- A visit-count trigger that starts an allowlist now starts it as an allowlist, not a blocklist
- Editing or deleting lists no longer ends a locked block early
- Deleting your last list or last trigger now reaches the helper
- Sites removed from a running allowlist lose access at once
- Allowlists have a setting that decides whether sites added during a block are allowed at once or after the block ends
- When an allowlist whose last site was removed ends, web access comes back
- A slow DNS lookup or a stuck system command no longer stalls the helper
- The app asks you to reinstall the helper when it is registered but not responding
- Several changes made in quick succession all reach the helper
- The Activate button is off for an empty allowlist, as it already was for an empty blocklist
- The app explains why an edit was not saved, such as an empty name or no days selected
- A trigger shows as active when it started a list
- The app sends its lists and triggers again when the helper comes back after being stopped
- An associated domain that is not a valid domain is rejected for a regex URL pattern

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
