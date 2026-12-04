#!/usr/bin/env python3
"""Watch guide builder tests. They use canned TMDB payloads and never call the network."""

from __future__ import annotations

import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(__file__))
import build_watch_guides as builder  # noqa: E402

PAYLOADS = {
    "/movie/100": {"id": 100, "title": "Finale", "poster_path": "/f.jpg", "backdrop_path": "/fb.jpg",
                   "release_date": "2026-12-16"},
    "/movie/1": {"id": 1, "title": "First", "poster_path": "/1.jpg", "release_date": "2008-04-30",
                 "runtime": 126, "genres": [{"name": "Action"}], "vote_average": 7.6, "popularity": 12.5},
    "/tv/9": {"id": 9, "name": "Show", "poster_path": "/s.jpg", "first_air_date": "2021-06-09",
              "genres": [{"name": "Drama"}], "vote_average": 8.1, "popularity": 40.0},
    "/tv/9/season/2": {"season_number": 2, "air_date": "2023-10-05", "poster_path": None,
                       "episodes": [{"runtime": 50}, {"runtime": None}, {"runtime": 45}]},
}


def source(entries):
    return {"id": "finale", "title": "Finale", "tagline": "Everything before Finale.",
            "target": {"kind": "movie", "movieID": 100}, "entries": entries}


class WatchGuideBuilderTests(unittest.TestCase):
    def test_story_position_follows_source_order(self):
        guide = builder.assemble_guide(source([
            {"kind": "season", "seriesID": 9, "seasonNumber": 2, "title": "Show"},
            {"kind": "movie", "movieID": 1, "title": "First"},
        ]), PAYLOADS.__getitem__)
        self.assertEqual([entry["key"] for entry in guide["entries"]], ["season-9-2", "movie-1"])
        self.assertEqual([entry["storyPosition"] for entry in guide["entries"]], [1, 2])

    def test_movie_entry_takes_tmdb_facts(self):
        guide = builder.assemble_guide(source([{"kind": "movie", "movieID": 1, "title": "x"}]), PAYLOADS.__getitem__)
        entry = guide["entries"][0]
        self.assertEqual(entry["title"], "First")
        self.assertEqual(entry["releaseDate"], "2008-04-30")
        self.assertEqual(entry["runtimeMinutes"], 126)
        self.assertEqual(entry["genres"], ["Action"])

    def test_season_sums_episode_runtimes_and_falls_back_to_series_poster(self):
        guide = builder.assemble_guide(
            source([{"kind": "season", "seriesID": 9, "seasonNumber": 2, "title": "Show"}]),
            PAYLOADS.__getitem__,
        )
        entry = guide["entries"][0]
        self.assertEqual(entry["runtimeMinutes"], 95)
        self.assertEqual(entry["episodeCount"], 3)
        self.assertEqual(entry["posterPath"], "/s.jpg")
        self.assertEqual(entry["releaseDate"], "2023-10-05")

    def test_target_comes_from_tmdb(self):
        guide = builder.assemble_guide(source([]) | {"entries": [{"kind": "movie", "movieID": 1}]},
                                       PAYLOADS.__getitem__)
        self.assertEqual(guide["target"]["movieID"], 100)
        self.assertEqual(guide["target"]["releaseDate"], "2026-12-16")
        self.assertEqual(guide["target"]["backdropPath"], "/fb.jpg")

    def test_essential_entry_keeps_its_note(self):
        guide = builder.assemble_guide(source([
            {"kind": "movie", "movieID": 1, "title": "x", "essential": True, "essentialNote": "Introduces the hero."},
            {"kind": "season", "seriesID": 9, "seasonNumber": 2, "title": "Show"},
        ]), PAYLOADS.__getitem__)
        self.assertTrue(guide["entries"][0]["essential"])
        self.assertEqual(guide["entries"][0]["essentialNote"], "Introduces the hero.")
        self.assertNotIn("essential", guide["entries"][1])

    def test_essential_without_note_is_rejected(self):
        with self.assertRaises(builder.SourceError):
            builder.validate_source(source([{"kind": "movie", "movieID": 1, "essential": True}]))

    def test_duplicate_entry_is_rejected(self):
        with self.assertRaises(builder.SourceError):
            builder.validate_source(source([
                {"kind": "movie", "movieID": 1},
                {"kind": "movie", "movieID": 1},
            ]))

    def test_entry_without_ids_is_rejected(self):
        with self.assertRaises(builder.SourceError):
            builder.validate_source(source([{"kind": "season", "seriesID": 9, "title": "No season"}]))

    def test_target_must_be_a_movie(self):
        bad = source([{"kind": "movie", "movieID": 1}])
        bad["target"] = {"kind": "series", "seriesID": 9}
        with self.assertRaises(builder.SourceError):
            builder.validate_source(bad)

    def test_checked_in_sources_are_valid(self):
        sources = builder.load_sources(builder.SOURCE_DIR)
        self.assertTrue(sources)
        for guide in sources:
            builder.validate_source(guide)


if __name__ == "__main__":
    unittest.main()
