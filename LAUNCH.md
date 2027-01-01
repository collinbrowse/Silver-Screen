# Launch plan

Two lists: what has to happen before the App Store launch, and what comes after it.
Ask Claude to add, remove, move, or check off items ("add widgets to post-launch",
"move onboarding to post-launch", "mark the TMDB logo done") and it edits this file.

## Pre-launch checklist

### Blocker: keep every library change history-safe (done in #37)

Accounts and social come next, and the first sign-in has to upload the library a person
already built, with its real dates. Today every save deletes the whole domain's rows
and inserts them again (`SQLiteLibraryStore.writeLists`, `writeAnnotations`,
`writeTVWatch`). The data itself survives, but the sync columns don't mean anything:

- `updated_at` is reset to "now" on every row whenever anything in that domain is saved,
  so the real date of a rating or review is lost from launch day on. A social feed needs
  that date, and it can't be recovered later.
- `revision` is always 1, so a sync engine can't tell which rows changed.
- Deletes are hard deletes, so there are no tombstones to sync a removal.
- `tv_episode_completed` has no timestamp, so "watched S1E3 on…" is never recorded.

- [x] Change the three writes from delete-and-reinsert to a diff: insert new rows, update
      only rows whose content changed (bump `revision`, set `updated_at`), and tombstone
      removed rows with `deleted_at`. Keep each domain's save one transaction.
- [x] Schema v3: add `created_at` to `library_list` and `annotation`, and `completed_at`
      to `tv_episode_completed`. Backfill from the best date already stored
      (`watched_at`, `added_at`, else the migration time).
- [x] Tests: saving one rating leaves other rows' `updated_at` and `revision` alone;
      removing a list item leaves a tombstone; the v2 to v3 migration keeps every row.
- [x] Update `PERSISTENCE.md` to say rows are now diffed.

### App Store requirements

- [x] Settings screen: feedback, support, privacy policy, data credits, acknowledgements, version
- [x] Privacy manifest declares crash, performance, diagnostic, and feedback data
- [x] `ITSAppUsesNonExemptEncryption = NO`, so uploads skip the export compliance question
- [x] Privacy policy and support pages in `docs/`
- [x] Turn on GitHub Pages: repo Settings → Pages → Deploy from a branch → `main`, `/docs`.
      Then check that `https://collinbrowse.github.io/Silver-Screen/privacy/` and `/support/` load.
- [x] Add a support email address to `docs/support.md` (Apple expects contact details on the support URL)
- [x] Sentry project settings: turn on "Prevent Storing of IP Addresses", so crash reports stay unlinked to a person
- [x] Add the official TMDB logo to Settings → Data Sources (TMDB's attribution rules ask for it)
- [x] App Store Connect privacy label, matching `PrivacyInfo.xcprivacy`:
      - Not linked to you: Crash Data, Performance Data (App Functionality); Other Diagnostic Data
        (App Functionality, Analytics); Product Interaction, Device ID, and Other User Content (Pro survey) (Analytics)
      - Linked to you: Email Address and Customer Support, only when someone sends feedback with an email (App Functionality)
      - Tracking: none
- [x] App Store Connect: privacy policy URL, support URL, Entertainment category, copyright, age rating questionnaire
- [x] App Review notes: no sign-in needed; all data is local
- [x] Large screens (decided): build the layouts for iPhone Duo first, then use its larger
      screens as the iPad screens. Base each layout on the available width (size classes),
      not on the device model, so one set of views serves both. iPad ships with those layouts
      (`TARGETED_DEVICE_FAMILY` stays `1,2`), and `marketing.py` captures a 13" iPad set
      plus iPhone Duo inner and outer sets.

### Age assurance (California, in force January 1, 2027)

- [x] Request the system age range where required; under 13 turns off usage counts, the Pro survey, and feedback
      (details: [`OBSERVABILITY.md`](OBSERVABILITY.md#age-signals))
- [x] Test on a device with a Sandbox Apple Account (iOS 27.3.1): under 13, 13–15, 18+, and a launch into onboarding
- [ ] Not tested on a device: 16–17 (same path as 13–15) and a decline. Unit tests cover the decline.
- [ ] Ship it to the App Store. New California downloads are covered now; earlier ones by July 1, 2027.

### Product

- [x] Onboarding: a first-launch flow that gets someone to a non-empty library (rate a few
      titles they've seen, start a watchlist) instead of an empty Library tab
- [x] Review prompt: SwiftUI `requestReview` after a good moment, such as the 5th saved rating, at most once per version, never after an error.
      Ratings saved during onboarding (before `onboardingCompletedAt`) do not count.
- [x] Analytics: pick the tool (see the decision below), then send a handful of anonymous
      events: onboarding finished, first rating, list created, title added to watchlist.
      Declare them on the privacy label as Product Interaction, not linked.
      Done with TelemetryDeck (#45, onboarding event in #43); signals confirmed arriving.
      Setup and verification: OBSERVABILITY.md → Product analytics.

### Infrastructure and automation

- [ ] Move the TMDB token off the device behind a small proxy, so the token can be rotated without an app update:
      1. [x] Write a Cloudflare Worker (free tier) that forwards `/3/*` to `api.themoviedb.org` and adds the bearer token, stored as a Worker secret. Deploy it and set the `TMDB_PROXY_URL` repository variable with [`worker/README.md`](worker/README.md).
      2. [x] Cache responses in the Worker for a few hours, and rate-limit by IP.
      3. [x] Add `TMDB_BASE_URL` to the xcconfig, point `TMDBRequestBuilder` at it, and remove `TMDB_ACCESS_TOKEN` from `Info.plist`. Images keep loading straight from `image.tmdb.org`, which needs no token.
      4. Optional: check an App Attest assertion in the Worker so only the real app can call it.
      5. After the release ships, rotate the token on TMDB, because older test builds contain it.
- [x] Daily TMDB health check: a scheduled GitHub Action calls a few endpoints the app
      uses with the CI token, checks the fields the DTOs decode, and opens an issue on failure
- [x] Weekly digest: a GitHub Action every Monday that pulls downloads, ratings, and new
      reviews from the App Store Connect API, plus crash-free sessions, top issues, and
      feedback count from Sentry, and posts them as a GitHub issue

### Launch

- [x] Public TestFlight link for a small beta group
- [x] Apple featuring nomination (App Store Connect → Featuring → Nominations), at least 3 weeks before release day
- [x] Refresh the `fresh` screenshots in `marketing/titles.json`, then `python3 scripts/marketing.py refresh`
- [ ] No pre-order and no press kit (decided)

### Decision needed: analytics

**Decided (October 16, 2026): TelemetryDeck, through a few lines of `URLSession` against its
v2 ingest API, so Sentry stays the only dependency.** App Store Connect Analytics keeps
covering downloads, conversion, and retention at no cost. Setup and verification are in
[`OBSERVABILITY.md`](OBSERVABILITY.md) under Product analytics.

Sentry reports crashes, errors, and performance. It doesn't do product analytics (funnels,
retention, feature use). Options:

- **App Store Connect Analytics**: free and already there. Downloads, conversion, and
  day-1/7/28 retention for people who share analytics with developers. No code.
- **TelemetryDeck**: privacy-first, made for Apple apps, free tier. It needs either a second
  allowed dependency (its Swift SDK) or a few lines of `URLSession` against its ingest API
  (no new dependency).
- **Your own endpoint**: the Worker from the TMDB proxy could take events too. Cheapest
  over time, but you'd build the dashboards yourself.

Whichever option wins, also keep a metrics history: one place where the weekly digest's
numbers (downloads, ratings, reviews, crash-free rates, feedback) and any product
analytics build up so they can be analyzed and charted over time. It could be plain
storage an AI agent reads to write a report on demand, or a dashboard of its own. Decide
later. Until then, each week's numbers live only in that week's digest issue.

## Post-launch features

### Accounts and social (`ROADMAP.md` phases 2–5)

- [ ] Sync outbox (phase 2), then Sign in with Apple and accounts (phase 3), then sync API (phase 4)
- [ ] First sign-in uploads the whole local library with its original dates. Nothing is lost or reset.
- [ ] Watched and Watchlist merge by kind when someone signs in on a second device
- [ ] Ratings and notes stay private by default. Anything written before accounts existed
      is never published without the person choosing to.
- [ ] Follows, shared lists (with who added each item), public ratings and reviews, activity feed (phase 5)
- [ ] Friends watching: a button on movie and show pages that says how many friends are
      watching it. Tapping it lists them. Needs follows and shared watch activity.
- [ ] Clubs: start a club, make it public or private, and join one. A club shows what it is
      watching and its members' activity.
- [ ] Account deletion inside the app (Apple requires it once accounts exist)

### Growth

- [x] Import from Letterboxd (CSV): Settings → Import from Letterboxd
- [ ] Import from Trakt, IMDb ratings, TV Time
- [x] Share cards: a rating, review, or list as an image for stories and messages (Diary → Share…, list → Share List)
- [ ] App Store In-App Events for Oscar nominations (late January) and the ceremony (March)

### Retention

- [x] Diary: watch dates and rewatches (needed before import can keep Letterboxd history)
- [ ] Local notifications: a new episode of a show in progress, a watchlist title arriving on your services
- [ ] "My services": pick your subscriptions and filter Browse and Watchlist to them
- [ ] Widgets: next episode, watchlist pick
- [ ] Stats and Year in Review

### Making money

- [ ] Pro demand test: "Pro is coming soon" survey in Settings and a one-time Library card
      (second day opened). Picks go to D1 through the Worker, counts reach the weekly digest,
      and `scripts/survey_report.py` shows the free-text answers.
      1. [x] App, Worker route, report script, and digest section
      2. [ ] Create the D1 database, apply the migration, deploy the Worker ([`worker/README.md`](worker/README.md#feature-survey))
      3. [ ] Add `CLOUDFLARE_D1_READ_TOKEN`, `CLOUDFLARE_ACCOUNT_ID`, and `SURVEY_D1_DATABASE_ID` repository secrets
      4. [ ] App Store Connect privacy label: add Other User Content, not linked, Analytics
- [ ] TMDB commercial agreement before any paid tier or ads; ask about JustWatch data at the same time
- [ ] Silver Screen Pro with StoreKit 2 (first-party, no new dependency): widgets, stats, notifications, later sync
- [ ] Pricing: one-time vs. yearly; free trial
- [ ] No ads

### Data

- [ ] Export the library as CSV and JSON for portability (after accounts; iCloud device backups cover phone loss until then)

### Quality

- [x] Offline handling: a reachability check so the app responds when the network drops (offline banner; error screens retry on reconnect)
- [ ] Snapshot tests for `Design/` components
- [x] Localization: Spanish, French, German, Brazilian Portuguese in `Localizable.xcstrings` (app UI only; App Store metadata and screenshots are still English)

### Automation

- [ ] Upload App Store metadata and screenshots through the App Store Connect API instead of pasting them
- [ ] Submit for review through the API (`release.py` stops at "submit in App Store Connect" today)
- [ ] Hold the phased rollout automatically if crash-free sessions drop below a threshold
