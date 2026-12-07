# Watch guides

A watch guide lists every film and season that leads into one release, such as
*Avengers: Doomsday*, in **story order** (the default) or **release order**, with progress taken from
the library the person already keeps.

## Where the data comes from

| Fact | Source |
| --- | --- |
| Which titles are in a guide | Hand-written source in `scripts/watch_guides/<guide-id>.json` |
| Story order | The order of `entries` in that source file |
| Release order | TMDB release and season premiere dates, sorted in the app |
| Posters, runtimes, genres | TMDB, copied into the bundled catalog |

Story order follows the studio's own published timeline (for Marvel, the Disney+
timeline order). Where the studio has not placed a title, the source entry carries a
`review` note explaining Silver Screen's own placement. Do **not** copy another site's
curated order, grades, or notes: fan guides such as marvelwatchlist.com claim those as
their own editorial content.

## Rebuilding the catalog

```bash
python3 scripts/build_watch_guides.py
```

The script reads every source file, asks TMDB (through the Silver Screen proxy by
default) for each entry's facts, and writes
`SilverScreen/Data/Resources/WatchGuides.json`. A failed TMDB call exits before the file
is written. Rebuild after adding a guide or entry, and once a new title has a firm
release date or runtime. Tests: `python3 scripts/test_build_watch_guides.py`.

## Adding a guide

1. Copy `scripts/watch_guides/avengers-doomsday.json` and change `id`, `title`,
   `tagline`, `franchise`, `keywords`, and `target.movieID`.
2. List entries in story order. A movie is `{"kind": "movie", "movieID": …}`. TV is one
   entry per season: `{"kind": "season", "seriesID": …, "seasonNumber": …}`.
3. Rebuild the catalog and commit both files.

## How the app uses it

- `WatchGuidesRepository` decodes the bundled file once. Malformed entries are skipped.
- A movie counts as watched when it is on the Watched list. A season counts as watched
  when every episode is checked off in the episode ledger. Seasons have no row eye:
  marking a row would mark the whole series, so seasons are checked off on their own screen.
  In the eye's place, a season row shows `EpisodeProgressRing`: the empty gray ring, with a
  thicker accent arc around it for the share of episodes watched, then a checkmark when
  all are.
- A guide is featured from 120 days before its target's release until 45 days after
  (`WatchGuidesRepository.featureLeadDays` and `featureTrailDays`). Featured guides get
  the Browse card and the Search shelf card; search results find a guide at any time.
- Dismissals and Library membership live in UserDefaults through
  `WatchGuidePreferencesStore`, which only `WatchGuidesRepository` touches.

- A guide screen always opens in story order. Release order is only a view on that
  screen's Sort and Filter menu and is not remembered; links on detail screens always
  number titles in story order.
- The guide's title sits centered between the back button and the toolbar buttons, with
  what the list shows (order, Essentials, Hide Watched) as a subtitle under it. The
  subtitle turns accent while a filter hides titles, and the menu offers Clear Filters.

- **Essentials:** a source entry can carry `"essential": true` with an `essentialNote`
  saying why (the builder rejects one without a note). The guide screen's Essentials Only
  toggle lists only those, numbered from 1, with progress counted over them and the note
  under each row. Essentials is Silver Screen's own pick, written down in the source's
  `essentialsSource`: every title that contributes meaningfully to the story leading
  into the target, leaving out standalone stories, anthologies, and side series; like Release order it is not remembered between visits.

## Where people find a guide

- **Browse:** a Watch Guide card above the list while the guide is featured. Its X hides
  the card on Browse for good; Search and the Library still list the guide.
- **Search:** while the guide is featured, a card shaped like the award cards leads the
  award section of the empty Search page. A query that matches a guide's title,
  franchise, or keywords (`marvel`, `mcu`, `doomsday`) shows it above the title results,
  featured or not.
- **Library:** once a movie from the guide is on Watched, or a series from it is on
  Watched or In Progress, the guide joins the top of the custom lists in Movies & TV.
  It sits among those lists and drags into any place like one (`LibraryCustomRow`; the
  lists store keeps list order, `WatchGuidePreferencesStore.libraryOrder` keeps which
  list each guide follows). It stays, even if that title is unmarked, until the person
  removes it (swipe or context menu). A removed guide does not come back on its own; the
  plus at the top right of the guide screen, where every title's list button sits, puts
  it back and flips to a checkmark; tapping the checkmark removes the guide.
- **Detail screens:** a movie, series, or season in a guide shows a card under its rating
  labeled Watch Guide, then the guide's name and
  "No. 3 of 63 in story order", that opens the guide. The target film's card says how
  many titles lead into it.
