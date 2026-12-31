---
name: release-ios
description: Release a new version of the Willpower iPhone and iPad app. Write the App Store release notes from what changed, upload a build to TestFlight, check it, and submit it to App Review. Use when the user asks to release, ship, or submit the iPhone or iOS app, or only to write its App Store release notes. Not for Mac releases, which use scripts/github-release.sh.
---

# Release the iPhone app

A request to release or submit covers all the steps, including the merge in step 2. Apple puts the version on sale as soon as it approves it. If the user asked for less, do only that. For notes, do steps 1 and 2 and leave the pull request open. For a TestFlight build, do step 3.

[DEVELOPMENT.md](../../../DEVELOPMENT.md#submit-a-version) explains the scripts and the setup of `asc`.

## 1. Find what changed

Run `scripts/appstore-changes.sh`. It prints the next version number, the commits since the last submitted version that change files of the iPhone app, and the changes to `CHANGELOG.md`.

Read the diff of each commit. The list is wider than what users notice, because `WillpowerKit` and the Xcode project also contain Mac code. Keep a change only if you can name what someone on an iPhone or iPad sees or gets from it. For a change in `WillpowerKit`, follow its callers, also through other `WillpowerKit` code, until you reach a file in `WillpowerMobile`, `WillpowerMobileShared`, `WillpowerMonitor`, or `WillpowerShield`, or a view from `Willpower` that the iPhone app shares. The changelog has wording to reuse, but it can leave out an iPhone change or not say that a change is only for the Mac. Trust the code.

Stop and tell the user if:

- No change is left. There is nothing to release.
- The script warns that the last version is not on sale yet. Apple does not accept another one until it is. Offer to prepare the notes.

Use the version number from the script. If it only raises the last number and the release has a new feature, raise the middle number instead: 2.1.0, not 2.0.1. Do not do that if the script says that the version is already open. Pass the version to every script below.

## 2. Write the release notes

Write them in `appstore/metadata/en-US/release_notes.txt`, in place of the last version's notes:

- Cover only the changes you kept. Mention the Mac only if the change is about using both, such as sync.
- Put the change that matters to the most people first. Leave out fixes nobody would have noticed.
- Write plain text. The App Store shows Markdown as it is typed. Start list items with "• ".
- Name buttons and screens as the iPhone app does.

If `CHANGELOG.md` lacks a change you kept, add it under `### Unreleased`.

Open a pull request with the notes, and list the commits you left out with a reason for each. For a release, merge it when its checks pass.

## 3. Upload a build

The scripts need a clean `main`. `git worktree list` shows which folder has it checked out. Work there, and run `git pull --ff-only` first. Leave that folder alone until the script ends. If it has changes that are not yours, stop and ask.

Run `scripts/testflight.sh <version>` in the background with a timeout of two hours. It uploads the build, tags its commit, and waits for Apple to process it. Stop it if it warns that the build is only for testing.

If it fails after the upload, do not upload again. Fix what it reports, such as a tag that was not pushed, and go on.

## 4. Check it

Run `scripts/appstore-submit.sh <version> --check` and `scripts/appstore-sync.sh --check`. If the first one says that `main` has newer commits, read them as in step 1. If the notes need a change, merge it as in step 2. Then upload again as in step 3. Go on only if both of these are true:

- The first script finds nothing that stops the submission, and its newest build is the one you uploaded.
- You can explain each difference in the text by a merged change or an edit on the website. The submission sends the first kind to Apple and commits the second kind to `main`.

## 5. Submit it

Run `scripts/appstore-submit.sh <version>`. If it stops, fix what it reports and run it again. It continues with the same version. After Apple rejects a version, merge the fix, upload a new build of the same version, and submit that. Ask the user about anything that is only on App Store Connect, such as the review contact or the privacy answers.

Tell the user the version, the build number, the release notes, and any warnings from the readiness checks.
