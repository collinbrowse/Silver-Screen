#!/usr/bin/env python3
"""Rebuild SilverScreen/Data/Resources/WatchGuides.json from scripts/watch_guides/*.json.

Each source file is a guide written by hand: its target title and every entry in
story order. This script asks TMDB for the facts (release dates, runtimes,
posters, genres) so release order, hours left, and rows work offline in the app.
Story position is the entry's place in the source list. Release order is sorted
from TMDB dates in the app.

A failed TMDB call exits before the file is replaced, so a timeout cannot wipe
the catalog. No third-party packages. Tests import this module and never hit the
network.

TMDB goes through the Silver Screen proxy by default (it adds the token). Set
TMDB_BASE_URL and TMDB_ACCESS_TOKEN to call TMDB directly.
"""

from __future__ import annotations

import argparse
import glob
import json
import os
import sys
import urllib.error
import urllib.request
from datetime import datetime, timezone

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SOURCE_DIR = os.path.join(ROOT, "scripts", "watch_guides")
OUTPUT = os.path.join(ROOT, "SilverScreen", "Data", "Resources", "WatchGuides.json")
DEFAULT_BASE_URL = "https://silverscreen-tmdb.cbrowse13.workers.dev/3"
# The proxy sits behind Cloudflare, which turns away Python's default agent.
USER_AGENT = "SilverScreenWatchGuides/1.0 (https://github.com/collinbrowse/Silver-Screen)"


class SourceError(Exception):
    """A guide source file is malformed. Fix the file; do not publish."""


def validate_source(source: dict) -> None:
    """Checks the hand-written fields the app depends on."""
    for field in ("id", "title", "tagline", "target", "entries"):
        if not source.get(field):
            raise SourceError(f"guide is missing {field}")
    target = source["target"]
    if target.get("kind") != "movie" or not isinstance(target.get("movieID"), int):
        raise SourceError(f"{source['id']}: target must be a movie with a movieID")
    seen: set[str] = set()
    for entry in source["entries"]:
        key = entry_key(entry)
        if key in seen:
            raise SourceError(f"{source['id']}: {key} is listed twice")
        seen.add(key)
        if entry.get("essential") and not entry.get("essentialNote"):
            raise SourceError(f"{source['id']}: {key} is essential but has no essentialNote")


def entry_key(entry: dict) -> str:
    """Stable id for an entry: `movie-<id>` or `season-<seriesID>-<number>`."""
    kind = entry.get("kind")
    if kind == "movie" and isinstance(entry.get("movieID"), int):
        return f"movie-{entry['movieID']}"
    if kind == "season" and isinstance(entry.get("seriesID"), int) and isinstance(entry.get("seasonNumber"), int):
        return f"season-{entry['seriesID']}-{entry['seasonNumber']}"
    raise SourceError(f"entry {entry.get('title', '?')} needs kind movie+movieID or season+seriesID+seasonNumber")


def movie_entry(source_entry: dict, payload: dict, story_position: int) -> dict:
    """Maps a TMDB /movie payload to a catalog entry."""
    return {
        "key": entry_key(source_entry),
        "kind": "movie",
        "movieID": payload["id"],
        "title": payload.get("title") or source_entry["title"],
        "posterPath": payload.get("poster_path"),
        "releaseDate": payload.get("release_date") or None,
        "runtimeMinutes": payload.get("runtime") or 0,
        "genres": [genre["name"] for genre in payload.get("genres", [])],
        "voteAverage": round(float(payload.get("vote_average") or 0), 3),
        "popularity": round(float(payload.get("popularity") or 0), 3),
        "storyPosition": story_position,
    }


def season_entry(source_entry: dict, series: dict, season: dict, story_position: int) -> dict:
    """Maps TMDB /tv and /tv/{id}/season/{n} payloads to a catalog entry.

    Runtime sums the season's episodes. Episodes TMDB has not timed yet count as zero.
    """
    episodes = season.get("episodes", [])
    return {
        "key": entry_key(source_entry),
        "kind": "season",
        "seriesID": series["id"],
        "seasonNumber": season["season_number"],
        "title": series.get("name") or source_entry["title"],
        "posterPath": season.get("poster_path") or series.get("poster_path"),
        "releaseDate": season.get("air_date") or None,
        "runtimeMinutes": sum(episode.get("runtime") or 0 for episode in episodes),
        "episodeCount": len(episodes),
        "genres": [genre["name"] for genre in series.get("genres", [])],
        "voteAverage": round(float(series.get("vote_average") or 0), 3),
        "popularity": round(float(series.get("popularity") or 0), 3),
        "seriesPosterPath": series.get("poster_path"),
        "seriesFirstAirDate": series.get("first_air_date") or None,
        "storyPosition": story_position,
    }


def assemble_guide(source: dict, fetch) -> dict:
    """Builds one catalog guide. `fetch(path)` returns a decoded TMDB payload."""
    validate_source(source)
    target = fetch(f"/movie/{source['target']['movieID']}")
    entries = []
    series_cache: dict[int, dict] = {}
    for position, source_entry in enumerate(source["entries"], start=1):
        if source_entry["kind"] == "movie":
            entry = movie_entry(source_entry, fetch(f"/movie/{source_entry['movieID']}"), position)
        else:
            series_id = source_entry["seriesID"]
            if series_id not in series_cache:
                series_cache[series_id] = fetch(f"/tv/{series_id}")
            season = fetch(f"/tv/{series_id}/season/{source_entry['seasonNumber']}")
            entry = season_entry(source_entry, series_cache[series_id], season, position)
        # Essentials are the hand-picked short list; the note says why the title made it.
        if source_entry.get("essential"):
            entry["essential"] = True
            entry["essentialNote"] = source_entry["essentialNote"]
        entries.append(entry)
    return {
        "id": source["id"],
        "title": source["title"],
        "tagline": source["tagline"],
        "franchise": source.get("franchise"),
        "keywords": sorted(set(source.get("keywords", []))),
        "target": {
            "movieID": target["id"],
            "title": target.get("title") or source["title"],
            "posterPath": target.get("poster_path"),
            "backdropPath": target.get("backdrop_path"),
            "releaseDate": target.get("release_date") or None,
        },
        "entries": entries,
    }


def make_fetch(base_url: str, access_token: str | None, opener=None):
    """Returns `fetch(path)` for TMDB. Any HTTP, network, or timeout error stops the build."""
    open_url = opener or urllib.request.urlopen

    def fetch(path: str) -> dict:
        request = urllib.request.Request(base_url.rstrip("/") + path, headers={"User-Agent": USER_AGENT})
        if access_token:
            request.add_header("Authorization", f"Bearer {access_token}")
        with open_url(request, timeout=30) as response:
            return json.load(response)

    return fetch


def load_sources(directory: str) -> list[dict]:
    sources = []
    for path in sorted(glob.glob(os.path.join(directory, "*.json"))):
        with open(path, encoding="utf-8") as handle:
            sources.append(json.load(handle))
    return sources


def write_catalog(path: str, catalog: dict) -> None:
    with open(path, "w", encoding="utf-8") as handle:
        json.dump(catalog, handle, indent=2, sort_keys=True, ensure_ascii=False)
        handle.write("\n")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--output", default=OUTPUT)
    parser.add_argument("--sources", default=SOURCE_DIR)
    args = parser.parse_args(argv)
    fetch = make_fetch(
        os.environ.get("TMDB_BASE_URL", DEFAULT_BASE_URL),
        os.environ.get("TMDB_ACCESS_TOKEN") or None,
    )
    try:
        guides = [assemble_guide(source, fetch) for source in load_sources(args.sources)]
    except (SourceError, OSError, KeyError, ValueError) as error:
        print(f"Watch guides not rebuilt: {error}", file=sys.stderr)
        return 1
    catalog = {
        "generatedAt": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "guides": sorted(guides, key=lambda guide: guide["id"]),
    }
    write_catalog(args.output, catalog)
    total = sum(len(guide["entries"]) for guide in guides)
    print(f"Wrote {len(guides)} guide(s), {total} entries, to {args.output}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
