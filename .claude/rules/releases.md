---
paths:
  - "Version.xcconfig"
  - "RELEASE.md"
  - "CHANGELOG.md"
  - "scripts/release.py"
  - "scripts/test_release.py"
  - ".github/workflows/release.yml"
---

# Releases

[`Version.xcconfig`](Version.xcconfig) is the only shipping version. The runbook is [`RELEASE.md`](RELEASE.md). Commands live in [`scripts/release.py`](scripts/release.py).

## Channels

- **Dev** is a Debug run. Bundle id `com.collinbrowse.thesilverscreen.dev`, display name Silver Dev. It does not advance the build number.
- **TestFlight** is an archive of the commit tagged `testflight/<marketing>+<build>`.
- **App Store** is that same commit, tagged `v<marketing>`. Promote it. Do not archive a second binary for the store.

## Rules

- Change versions with `python3 scripts/release.py`. Leave `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` out of the app target in `project.pbxproj` — those lines override the xcconfig. Test targets keep their own numbers.
- A feature commit does not bump the version. `bump` is for the next marketing version. `cut` is the only thing that advances the build.
- Release notes are for the people using the app, on TestFlight and the App Store alike: what they will see and what we want them to notice, in plain words. Never PR titles, file or type names, CI, scripts, or marketing work.
- Every PR fills `## Release Notes`: one bullet per change worth pointing out, `Minor: …` for a small fix or UI tweak, or `None` when users won't see it. `cut` builds the TestFlight notes from those sections since the latest ancestor `testflight/*` tag, highlights first, then the `Minor:` items under "Bug fixes and other improvements" (optional `## [Unreleased]` bullets prepend). Preview with `notes` before cutting, and write an Unreleased bullet for any PR it lists as missing notes.
- App Store "What's New" is `metadata.whatsNew` in [`marketing/titles.json`](marketing/titles.json), rendered by `marketing.py metadata`. Same idea, shorter: the version's headline features, with every small fix folded into one "Bug fixes and other improvements" line. Update it when the marketing version changes. It may not name other apps or services.
- `cut` and `promote` commit or tag from a clean tree. Do not hand-tag, and do not retarget `v*` without `promote --retarget`.
- Upload uses an App Store Connect API key from the environment. Never commit a `.p8` file.
- No Fastlane and no other third-party release tool. Archive with `scripts/release.py archive`.
- Pushing a `testflight/*` tag runs [`.github/workflows/release.yml`](.github/workflows/release.yml) (archive, upload, TestFlight notes, Sentry dSYMs). Prefer that over a local archive for shipping builds.
- Debug is Silver Dev / `.dev`. Release (TestFlight and App Store) is Silver Screen / shipping bundle id. Never put Dev branding on Release. `python3 scripts/release.py check` and `archive` enforce this.
