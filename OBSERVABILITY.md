# Observability

Sentry is the only third-party SDK. Product analytics go to TelemetryDeck
through first-party code, with no SDK. Agent rules live in
[`.claude/rules/observability.md`](.claude/rules/observability.md).

## Release health

Each TestFlight / App Store build should appear in Sentry as release
`<MARKETING_VERSION>+<BUILD>` (same numbers as `testflight/<marketing>+<build>`).

After a cut uploads:

1. Confirm the release exists and dSYMs are processed.
2. Watch crash-free sessions for that release on TestFlight before `promote`.
3. After App Store phased release starts, watch the same release for regressions.

## Bad build runbook

| Situation | Action |
| --- | --- |
| TestFlight build is bad | Do **not** `promote`. Cut a fix; new `testflight/` tag uploads a new build. |
| App Store phased release is bad | `python3 scripts/release.py rollout --halt` (pauses phased exposure). Fix, cut, upload, promote/retarget as in [`RELEASE.md`](RELEASE.md). |
| Crash spike on a release | Open the Sentry release → top issues → map to changelog PRs for that `testflight/` tag. |

## Scheduled checks

Two GitHub Actions file issues instead of sending email. Both run from
Actions → Run workflow too.

| Workflow | When | Files |
| --- | --- | --- |
| [`tmdb-health.yml`](.github/workflows/tmdb-health.yml) | Daily, 13:00 UTC | On failure, a comment on the open `tmdb-health` issue, or a new one. Close the issue once it's fixed. |
| [`weekly-digest.yml`](.github/workflows/weekly-digest.yml) | Monday, 15:00 UTC | A `weekly-digest` issue titled “Weekly digest – <date>” for the previous Monday–Sunday |

[`scripts/tmdb_health.py`](scripts/tmdb_health.py) calls the movie, collection,
review, TV series/season/episode, watch provider, person, now playing,
upcoming, on the air, and search endpoints with the same `append_to_response`
sections as the app, and checks every field the DTOs in
`SilverScreen/Data/Networking` decode. When a DTO changes, change its schema
there too.

[`scripts/weekly_digest.py`](scripts/weekly_digest.py) shows week-over-week
change by reading a hidden metrics block from the previous digest issue.
Crash-free change is shown only when both weeks cover the same release. Before
launch the App Store sections say there is no data yet. Preview the body
locally with `python3 scripts/weekly_digest.py --dry-run`.

Repository secrets:

| Secret | Used by | Purpose |
| --- | --- | --- |
| `TMDB_ACCESS_TOKEN` | TMDB health | Same token as the release job |
| `ASC_KEY_ID` / `ASC_ISSUER_ID` / `ASC_API_KEY_P8` | Digest | Same App Store Connect key as the release job. Sales reports need the Admin, Finance, or Sales role. |
| `ASC_VENDOR_NUMBER` | Digest | Sales and Trends vendor number (App Store Connect → Payments and Financial Reports, top left). Without it the digest skips downloads. |
| `SENTRY_READ_TOKEN` | Digest | Read-only Sentry token with `org:read`, `project:read`, and `event:read`. Kept apart from the release job's `SENTRY_AUTH_TOKEN`, which uploads dSYMs and has write access. The workflow passes it to the script as `SENTRY_AUTH_TOKEN`. |
| `SENTRY_ORG` / `SENTRY_PROJECT` | Digest | Organization and project slugs |
| `CLOUDFLARE_D1_READ_TOKEN` | Digest | Cloudflare API token with Account → D1 → Read, for Pro survey counts. The workflow passes it as `CLOUDFLARE_API_TOKEN`. |
| `CLOUDFLARE_ACCOUNT_ID` / `SURVEY_D1_DATABASE_ID` | Digest | The account and the `silverscreen-survey` database id (`npx wrangler@4 d1 list`) |

`GITHUB_TOKEN` comes from Actions; each workflow asks for `issues: write`.
The average rating comes from the public iTunes lookup API (US storefront),
because the App Store Connect API has reviews but no aggregate rating.

## Product analytics

The Pro survey's answers are not analytics: they go to the Worker's D1 database
([`worker/README.md`](worker/README.md#feature-survey)) and are read with
`scripts/survey_report.py`. TelemetryDeck only counts the survey funnel
(card shown, opened, submitted), so the share of people who answer can be read
next to sessions.

[TelemetryDeck](https://telemetrydeck.com/) counts sessions and seven anonymous
events. The app
posts them to the [v2 ingest API](https://telemetrydeck.com/docs/ingest/v2) with
`URLSession` in
[`TelemetryDeckClient.swift`](SilverScreen/Data/Networking/TelemetryDeckClient.swift);
the events and the opt-out are in [`Analytics.swift`](SilverScreen/Support/Analytics.swift).

| Signal type | Sent when | Sent from |
| --- | --- | --- |
| `TelemetryDeck.Session.started` | Launch, and returning after more than 5 minutes in the background (the SDK's rule) | `AnalyticsSessionTracker`, called by `SceneDelegate` |
| `TelemetryDeck.Acquisition.newInstallDetected` | Just before the first session (again after turning sharing back on) | `TelemetryDeckClient` |
| `Onboarding.finished` | Onboarding's last step, or Continue after its Letterboxd import, is finished (not skipped) | `OnboardingGate.finish()` |
| `Library.firstRatingSaved` | A score is saved and no other title had one | `AnnotationsRepository.save` / `saveScore` |
| `Library.listCreated` | A custom list is created | `ListsRepository.createList` |
| `Library.titleAddedToWatchlist` | A title is newly put on Watchlist | `ListsRepository` add and toggle |
| `ProSurvey.cardShown` | The Library survey card first appears (once per install) | `ProSurveyPrompt.cardAppeared()` |
| `ProSurvey.opened` | The survey screen appears, from Settings or the card | `ProSurveyViewModel.appeared()` |
| `ProSurvey.submitted` | The Worker accepts answers | `ProSurveyPrompt` after `ProSurveyViewModel.submit()` |

The two `TelemetryDeck.` types use the SDK's names, so the dashboard's built-in
session, active-user, and retention charts work without the SDK. The repositories
send the `Library.*` events after the write is saved, so every screen that saves
reports the same way and a failed save sends nothing.

Each signal carries the app ID, a SHA-256 of a random per-install UUID
(`clientUser`), the session ID (new each session), the type, and these fields,
named as the SDK names them:

| Fields | Values |
| --- | --- |
| `TelemetryDeck.AppInfo.*` | Version and build |
| `TelemetryDeck.Device.*` | Model identifier (`iPhone17,3`; a simulator reports the model it simulates), iOS version, platform, orientation (`Portrait` / `Landscape` / `Unknown`), screen size in points |
| `TelemetryDeck.Acquisition.firstSessionDate` | Day of the first session, `yyyy-MM-dd` |
| `TelemetryDeck.Retention.*` | Total sessions, distinct days used, distinct days in the last 30 |

Never a title, list name, rating, note, or search. A model identifier is shared by
every device of that model, so it does not single anyone out. TelemetryDeck salts
and hashes `clientUser` again on arrival. `SceneDelegate` reports orientation and
screen size (UIKit stays in the delegates); signals sent before it first reports
leave those fields out. Session and day counts live in UserDefaults. Settings →
Share Anonymous Usage turns it all off and forgets the install UUID and the counts,
so turning it back on looks like a new install. Events wait about 5 seconds in memory and
go up as one request. Offline or 5xx uploads retry with backoff (30 s doubling
to 15 min); a 4xx is dropped. Nothing is written to disk, so events queued when
the app is killed are lost — fine for counts.

Debug builds (simulator, Xcode runs, unit tests) and TestFlight installs send in
TelemetryDeck's **test mode**, so they never reach production charts. Only App
Store installs send production signals. TestFlight and the App Store run the same
Release binary, so the outbox asks StoreKit (`AppTransaction`, whose environment
is `sandbox` on TestFlight and `xcode` for Xcode installs) before its first upload.
Until StoreKit answers, the outbox holds the batch and retries with the usual
backoff, so the new-install signal cannot leak; after three holds it sends as built. Demo launches for marketing screenshots send
nothing. With no app ID, analytics is off and sends nothing.

### Age signals

Some laws make apps ask the operating system for the person's age range. California's
[Digital Age Assurance Act](https://leginfo.legislature.ca.gov/faces/billTextClient.xhtml?bill_id=202520260AB1856)
(Civil Code 1798.500–1798.504, in force January 1, 2027) covers every app, requires the
request on download and launch (by July 1, 2027 for earlier downloads), and bans asking
when no law requires it. This is an engineering summary, not legal advice.

[`AgeCheck`](SilverScreen/Support/AgeCheck.swift) runs once per launch:

1. `requiredRegulatoryFeatures` (iOS 26.4+) says whether this person must share an age
   range. Apple keeps the region list, so other states are covered as Apple adds them.
2. If so, `requestAgeRange` asks with gates 13, 16, and 18, the law's brackets. An
   answer or a decline stands for 30 days; a failed request is tried again next launch.
3. [`AgeCheckStore`](SilverScreen/Data/Persistence/AgeCheckStore.swift) keeps only
   "under 13" or "cleared" and the date asked. Never log, send, or tag events with either.

| | Under 13 | Everyone else, including unknown or declined |
| --- | --- | --- |
| TelemetryDeck | Off; install ID and counts deleted | On, unless opted out |
| Pro survey, Send Feedback | Hidden | Shown |
| Sentry crash and error reports, release health | On | On |
| Sentry timing data | Off | 1 in 5 sessions |

`HeldAnalytics` keeps events in memory until the check finishes. Timing data stays off
until a first check has cleared the person, because Sentry starts before the check.

To see the under-13 state in a Debug build, launch with `-ageCheckStatus under13`. To
test the real request, use a device with a Sandbox Apple Account: Settings → Developer →
Sandbox Apple Account → Manage → Age Assurance. The app needs the Declared Age Range
capability on its App ID.

### Setup

1. In the [TelemetryDeck dashboard](https://dashboard.telemetrydeck.com/), create
   the app "Silver Screen" and copy its **App ID** (a UUID) from the app's settings.
2. Locally, add it to the gitignored `Secrets.xcconfig`:
   `TELEMETRYDECK_APP_ID = <the UUID>` (template:
   [`Secrets.example.xcconfig`](Secrets.example.xcconfig)).
3. For TestFlight and App Store builds, add the repository secret
   `TELEMETRYDECK_APP_ID`. [`release.yml`](.github/workflows/release.yml) writes it
   into `Secrets.xcconfig` and warns when it is missing.
   `scripts/release.py archive` fails if the archived ID is set but is not a UUID.

The app ID is not a credential (it ships in the binary), but it lives with the
other per-environment values so a fresh clone sends nothing.

### Verify signals arrive

1. Build and run a Debug build with the app ID set.
2. Create a list, add a title to Watchlist, and rate a title in a library that has no ratings.
3. Within a few seconds, open TelemetryDeck, turn on **Test Mode** in the dashboard,
   and check Explore → Recent Signals for `TelemetryDeck.Session.started`,
   `TelemetryDeck.Acquisition.newInstallDetected`, and the `Library.*` types. Open
   one and check its payload has the model, orientation, and retention fields.
4. After a TestFlight build, check the same signals arrive from a TestFlight
   install with Test Mode still **on**, and that none appear with it off.

### Onboarding event

`OnboardingGate` takes `analytics: any AnalyticsClient` (`SceneDelegate` passes
`dependencies.analytics`). `finish()` sends `.onboardingFinished` right after it
writes `onboardingCompletedAt`; `skip()` sends nothing. `OnboardingGateTests`
covers both with `SpyAnalyticsClient`.

### Adding an event

Add a case to `AnalyticsEvent` with a `Scope.eventName` raw value (leave the
`TelemetryDeck.` scope to the SDK names above), send it where the action is saved,
add a test with `SpyAnalyticsClient`, and add it to the table above. Keep it a
bare count: no payload from user content. A new device or app field goes in
`TelemetryDeckSignalFactory.defaultPayload` (fixed per launch) or
`AnalyticsDisplay` (changes during a launch), under the SDK's key when it has one. If it measures a
new kind of data, update `PrivacyInfo.xcprivacy`, the privacy policy in
[`docs/privacy.md`](docs/privacy.md), and the App Store privacy label.

## Alerts (configure in Sentry UI)

- Crash-free session rate drops on a new release.
- Spike in error events tagged `category:networking` or `category:persistence`.

Do not enable Session Replay or user identification without a product decision.
