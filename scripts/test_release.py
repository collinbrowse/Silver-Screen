#!/usr/bin/env python3
"""Tests for the release version, changelog, and git tag flow."""

from __future__ import annotations

import io
import json
import subprocess
import tempfile
import unittest
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path
from unittest import mock

import release

VERSION = """// comment
MARKETING_VERSION = 0.1.1
CURRENT_PROJECT_VERSION = 1
"""

CHANGELOG = """# Changelog

## [Unreleased]

- Stars stay in sync.

## [0.1.1] - 2026-09-27

- Baseline.
"""

PBXPROJ = """
C77D45592788B823003D8011 /* Debug */ = {
	isa = XCBuildConfiguration;
	buildSettings = {
		INFOPLIST_KEY_CFBundleDisplayName = "Silver Dev";
		PRODUCT_BUNDLE_IDENTIFIER = com.collinbrowse.thesilverscreen.dev;
		DEVELOPMENT_TEAM = 84XX2W7G34;
	};
	name = Debug;
};
C77D455A2788B823003D8011 /* Release */ = {
	isa = XCBuildConfiguration;
	buildSettings = {
		INFOPLIST_KEY_CFBundleDisplayName = "Silver Screen";
		PRODUCT_BUNDLE_IDENTIFIER = com.collinbrowse.thesilverscreen;
		DEVELOPMENT_TEAM = 84XX2W7G34;
	};
	name = Release;
};
C77D455C2788B823003D8011 /* Debug */ = {
	isa = XCBuildConfiguration;
	buildSettings = {
		MARKETING_VERSION = 1.0;
		CURRENT_PROJECT_VERSION = 1;
		PRODUCT_BUNDLE_IDENTIFIER = com.collinbrowse.thesilverscreen.tests;
	};
	name = Debug;
};
"""

EXPORT = """<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>method</key>
	<string>app-store-connect</string>
	<key>teamID</key>
	<string>84XX2W7G34</string>
	<key>manageAppVersionAndBuildNumber</key>
	<false/>
</dict>
</plist>
"""


def git(root: Path, *args: str) -> str:
    result = subprocess.run(
        ["git", *args], cwd=root, text=True, capture_output=True, check=True
    )
    return result.stdout.strip()


def merge_pr(root: Path, number: int, branch: str, title: str, files: dict[str, str]) -> None:
    """Land a GitHub-style merge commit so cut can read the PR title."""
    subprocess.run(["git", "checkout", "-b", branch], cwd=root, check=True, capture_output=True)
    for relative, contents in files.items():
        path = root / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(contents, encoding="utf-8")
        subprocess.run(["git", "add", relative], cwd=root, check=True)
    subprocess.run(
        ["git", "commit", "-m", f"wip: {title}"],
        cwd=root,
        check=True,
        capture_output=True,
    )
    subprocess.run(["git", "checkout", "main"], cwd=root, check=True, capture_output=True)
    message = f"Merge pull request #{number} from test/{branch}\n\n{title}"
    subprocess.run(
        ["git", "merge", "--no-ff", branch, "-m", message],
        cwd=root,
        check=True,
        capture_output=True,
    )
    subprocess.run(["git", "branch", "-d", branch], cwd=root, check=True, capture_output=True)


# PR descriptions by number for the fake GitHub. Tests never call gh.
PR_BODIES: dict[int, str] = {}


def setUpModule() -> None:
    patcher = mock.patch.object(release, "fetch_pr_body", lambda _root, number: PR_BODIES.get(number))
    patcher.start()
    unittest.addModuleCleanup(patcher.stop)


def notes_body(*bullets: str) -> str:
    """A PR description with a Release Notes section holding `bullets`."""
    lines = "\n".join(f"- {bullet}" for bullet in bullets)
    return f"## Summary\n\nInternal.\n\n## Release Notes\n\nWhat users see.\n\n{lines}\n\n## Test Plan\n\n- x\n"


def make_repo(tmp: Path) -> None:
    subprocess.run(["git", "init", "-b", "main"], cwd=tmp, check=True, capture_output=True)
    subprocess.run(["git", "config", "user.email", "test@example.com"], cwd=tmp, check=True)
    subprocess.run(["git", "config", "user.name", "Release Test"], cwd=tmp, check=True)
    (tmp / "Version.xcconfig").write_text(VERSION, encoding="utf-8")
    (tmp / "CHANGELOG.md").write_text(CHANGELOG, encoding="utf-8")
    (tmp / "Config.xcconfig").write_text('#include "Version.xcconfig"\n', encoding="utf-8")
    project = tmp / "SilverScreen.xcodeproj"
    project.mkdir()
    (project / "project.pbxproj").write_text(PBXPROJ, encoding="utf-8")
    dist = tmp / "distribution"
    dist.mkdir()
    (dist / "ExportOptions.plist").write_text(EXPORT, encoding="utf-8")
    subprocess.run(["git", "add", "."], cwd=tmp, check=True)
    subprocess.run(["git", "commit", "-m", "init"], cwd=tmp, check=True, capture_output=True)


class VersionTests(unittest.TestCase):
    def test_parse_and_bump(self) -> None:
        version = release.parse_version(VERSION)
        self.assertEqual(version, release.Version("0.1.1", 1))
        self.assertEqual(release.bump_marketing(version, "patch"), release.Version("0.1.2", 1))
        self.assertEqual(release.bump_marketing(version, "minor"), release.Version("0.2.0", 1))
        self.assertEqual(release.bump_marketing(version, "major"), release.Version("1.0.0", 1))
        self.assertEqual(release.next_build(version).testflight_tag, "testflight/0.1.1+2")
        self.assertEqual(version.appstore_tag, "v0.1.1")

    def test_patch_carries_two_digits(self) -> None:
        version = release.Version("0.1.9", 4)
        self.assertEqual(release.bump_marketing(version, "patch").marketing, "0.1.10")

    def test_rejects_prerelease_and_zero_build(self) -> None:
        with self.assertRaises(release.ReleaseError):
            release.parse_version("MARKETING_VERSION = 1.2.3-beta\nCURRENT_PROJECT_VERSION = 1\n")
        with self.assertRaises(release.ReleaseError):
            release.parse_version("MARKETING_VERSION = 1.2\nCURRENT_PROJECT_VERSION = 1\n")
        with self.assertRaises(release.ReleaseError):
            release.parse_version("MARKETING_VERSION = 1.2.3\nCURRENT_PROJECT_VERSION = 0\n")

    def test_render_replaces_values_and_keeps_comments(self) -> None:
        rendered = release.render_version(VERSION, release.Version("1.4.0", 12))
        self.assertIn("// comment", rendered)
        self.assertEqual(release.parse_version(rendered), release.Version("1.4.0", 12))


class ChangelogTests(unittest.TestCase):
    def test_cut_writes_provided_notes_and_clears_unreleased(self) -> None:
        updated, notes = release.changelog_after_cut(
            CHANGELOG, release.Version("0.1.1", 2), "2026-09-27", "- Stars stay in sync."
        )
        self.assertEqual(notes, "- Stars stay in sync.")
        self.assertIn("## [0.1.1+2] - 2026-09-27\n\n- Stars stay in sync.", updated)
        self.assertIn("## [0.1.1] - 2026-09-27", updated)
        _, body, _ = release.split_unreleased(updated)
        self.assertEqual(release.meaningful_notes(body), "")

    def test_empty_notes_get_a_placeholder(self) -> None:
        text = "# Changelog\n\n## [Unreleased]\n\n<!-- placeholder -->\n"
        updated, notes = release.changelog_after_cut(
            text, release.Version("0.2.0", 3), "2026-10-01", ""
        )
        self.assertEqual(notes, "- No notes recorded.")
        self.assertIn("## [0.2.0+3] - 2026-10-01", updated)

    def test_missing_unreleased_section_fails(self) -> None:
        with self.assertRaises(release.ReleaseError):
            release.split_unreleased("# Changelog\n\n## [0.1.1]\n")

    def test_notes_for_version_reads_cut_section(self) -> None:
        text = (
            "# Changelog\n\n## [Unreleased]\n\n"
            "## [0.1.1+5] - 2026-10-12\n\n- One.\n- Two.\n\n"
            "## [0.1.1+4] - 2026-10-02\n\n- Older.\n"
        )
        self.assertEqual(
            release.notes_for_version(text, release.Version("0.1.1", 5)),
            "- One.\n- Two.",
        )
        with self.assertRaises(release.ReleaseError):
            release.notes_for_version(text, release.Version("0.1.1", 9))

    def test_pr_summary_from_merge_and_squash(self) -> None:
        self.assertEqual(
            release.pr_summary_from_commit(
                "Merge pull request #26 from collinbrowse/rename/silver-screen",
                "Rename TheSilverScreen to SilverScreen\n\nCo-authored-by: Cursor <cursoragent@cursor.com>\n",
            ),
            "Rename TheSilverScreen to SilverScreen.",
        )
        self.assertEqual(
            release.pr_summary_from_commit("Unified Search preview (#22)", ""),
            "Unified Search preview.",
        )
        self.assertIsNone(
            release.pr_summary_from_commit("Fix stop-hook hangs by splitting builds", "")
        )
        self.assertIsNone(
            release.pr_summary_from_commit("Merge main into feature/tv-in-progress.", "sync")
        )

    def test_release_notes_section_stops_at_the_next_heading(self) -> None:
        body = "## Summary\nx\n## release notes\n- One\n## Test Plan\n- y\n"
        self.assertEqual(release.release_notes_section(body), "- One")
        self.assertIsNone(release.release_notes_section("## Summary\nx\n"))

    def test_parse_release_notes_splits_minor_and_ignores_prose_and_none(self) -> None:
        section = "Explain it.\n\n- New thing\n* minor: small fix\n- None\n<!-- note -->"
        self.assertEqual(release.parse_release_notes(section), (["New thing."], ["small fix."]))
        self.assertEqual(release.parse_release_notes("None"), ([], []))

    def test_format_release_notes_without_minor_has_no_group(self) -> None:
        self.assertEqual(release.format_release_notes(["A."], []), "- A.")

    def test_format_release_notes_lists_a_repeated_bullet_once(self) -> None:
        self.assertEqual(
            release.format_release_notes(["A.", "A."], ["Awards updated.", "Awards updated."]),
            "- A.\n- Bug fixes and other improvements:\n  - Awards updated.",
        )

    def test_pr_number_from_merge_and_squash(self) -> None:
        self.assertEqual(release.pr_number_from_commit("Merge pull request #26 from o/b"), 26)
        self.assertEqual(release.pr_number_from_commit("Feature (#27)"), 27)
        self.assertIsNone(release.pr_number_from_commit("Plain commit"))

    def test_format_pr_notes(self) -> None:
        self.assertEqual(
            release.format_pr_notes(
                ["Collapse long award lists behind Show more", "Rename TheSilverScreen to SilverScreen."]
            ),
            "- Collapse long award lists behind Show more.\n"
            "- Rename TheSilverScreen to SilverScreen.",
        )


class ProjectTests(unittest.TestCase):
    def test_app_target_version_override_fails_and_tests_do_not(self) -> None:
        self.assertEqual(release.version_overrides(PBXPROJ), [])
        drifted = PBXPROJ.replace(
            "PRODUCT_BUNDLE_IDENTIFIER = com.collinbrowse.thesilverscreen.dev;",
            "MARKETING_VERSION = 9.9.9;\n\t\tPRODUCT_BUNDLE_IDENTIFIER = com.collinbrowse.thesilverscreen.dev;",
        )
        problems = release.version_overrides(drifted)
        self.assertEqual(len(problems), 1)
        self.assertIn("MARKETING_VERSION", problems[0])

    def test_release_cannot_use_dev_display_name(self) -> None:
        self.assertEqual(release.channel_branding(PBXPROJ), [])
        contaminated = PBXPROJ.replace(
            'INFOPLIST_KEY_CFBundleDisplayName = "Silver Screen";',
            'INFOPLIST_KEY_CFBundleDisplayName = "Silver Dev";',
        )
        problems = release.channel_branding(contaminated)
        self.assertEqual(len(problems), 1)
        self.assertIn("Silver Dev", problems[0])
        self.assertIn("Silver Screen", problems[0])

    def test_release_cannot_use_dev_bundle_id(self) -> None:
        swapped = PBXPROJ.replace(
            "PRODUCT_BUNDLE_IDENTIFIER = com.collinbrowse.thesilverscreen;",
            "PRODUCT_BUNDLE_IDENTIFIER = com.collinbrowse.thesilverscreen.dev;",
            1,
        )
        # Keep the Debug block unique so both configs still parse as app targets.
        swapped = swapped.replace(
            "PRODUCT_BUNDLE_IDENTIFIER = com.collinbrowse.thesilverscreen.dev;\n\t\tDEVELOPMENT_TEAM",
            "PRODUCT_BUNDLE_IDENTIFIER = com.collinbrowse.thesilverscreen;\n\t\tDEVELOPMENT_TEAM",
            1,
        )
        problems = release.channel_branding(swapped)
        self.assertTrue(any("Release" in problem and "bundle id" in problem for problem in problems))

    def test_workspace_release_files_agree(self) -> None:
        root = Path(__file__).resolve().parents[1]
        self.assertEqual(release.collect_problems(root), [])


class ArchiveTests(unittest.TestCase):
    def test_embedded_config_accepts_escaped_and_plain_dsn(self) -> None:
        for dsn in ("https:/$()/abc@o1.ingest.us.sentry.io/2", "https://abc@o1.ingest.us.sentry.io/2"):
            info = {"TMDBAccessToken": "eyJtoken", "SentryDSN": dsn}
            self.assertEqual(release.embedded_config_problems(info), [])

    def test_embedded_config_rejects_truncated_dsn_and_missing_token(self) -> None:
        # What xcconfig leaves of an unescaped https:// DSN.
        problems = release.embedded_config_problems(
            {"TMDBAccessToken": "$(TMDB_ACCESS_TOKEN)", "SentryDSN": "https:"}
        )
        self.assertEqual(len(problems), 2)
        self.assertIn("TMDBAccessToken", problems[0])
        self.assertIn("SentryDSN", problems[1])

    def test_embedded_config_accepts_proxy_without_token(self) -> None:
        dsn = "https://abc@o1.ingest.us.sentry.io/2"
        for base_url in ("https:/$()/silverscreen-tmdb.example.workers.dev/3", "https://tmdb.example.com/3"):
            info = {"TMDBAccessToken": "", "TMDBBaseURL": base_url, "SentryDSN": dsn}
            self.assertEqual(release.embedded_config_problems(info), [])
        direct = {"TMDBAccessToken": "eyJtoken", "TMDBBaseURL": "https://api.themoviedb.org/3", "SentryDSN": dsn}
        self.assertEqual(release.embedded_config_problems(direct), [])

    def test_embedded_config_rejects_token_in_proxy_build(self) -> None:
        info = {
            "TMDBAccessToken": "eyJtoken",
            "TMDBBaseURL": "https://silverscreen-tmdb.example.workers.dev/3",
            "SentryDSN": "https://abc@o1.ingest.us.sentry.io/2",
        }
        problems = release.embedded_config_problems(info)
        self.assertEqual(len(problems), 1)
        self.assertIn("still contains TMDBAccessToken", problems[0])

    def test_embedded_config_rejects_truncated_proxy_url_and_missing_direct_token(self) -> None:
        dsn = "https://abc@o1.ingest.us.sentry.io/2"
        # What xcconfig leaves of an unescaped https:// base URL.
        truncated = release.embedded_config_problems({"TMDBAccessToken": "", "TMDBBaseURL": "https:", "SentryDSN": dsn})
        self.assertEqual(len(truncated), 1)
        self.assertIn("TMDBBaseURL", truncated[0])
        direct = release.embedded_config_problems(
            {"TMDBAccessToken": "", "TMDBBaseURL": "https://api.themoviedb.org/3", "SentryDSN": dsn}
        )
        self.assertEqual(len(direct), 1)
        self.assertIn("TMDBAccessToken", direct[0])

    def test_embedded_config_allows_missing_analytics_id_and_rejects_malformed_one(self) -> None:
        base = {"TMDBAccessToken": "eyJtoken", "SentryDSN": "https://abc@o1.ingest.us.sentry.io/2"}
        for app_id in ("", "$(TELEMETRYDECK_APP_ID)", "B97579B6-FFB8-4AC5-AAA7-DA5796CC5DCE"):
            self.assertEqual(release.embedded_config_problems({**base, "TelemetryDeckAppID": app_id}), [])
        problems = release.embedded_config_problems({**base, "TelemetryDeckAppID": "not-an-id"})
        self.assertEqual(len(problems), 1)
        self.assertIn("TelemetryDeckAppID", problems[0])

    def test_key_path_must_be_named_for_altool(self) -> None:
        self.assertIsNone(release.key_path_problem("ABC123", "/tmp/keys/AuthKey_ABC123.p8"))
        self.assertIsNone(release.key_path_problem("ABC123", ""))
        problem = release.key_path_problem("ABC123", "/tmp/AuthKey.p8")
        self.assertIsNotNone(problem)
        self.assertIn("AuthKey_ABC123.p8", problem)


class WaitTests(unittest.TestCase):
    def test_wait_for_polls_until_found(self) -> None:
        results = iter([None, None, "build-1"])
        sleeps: list[float] = []
        found = release.wait_for(
            lambda: next(results), timeout=600, interval=30, sleep=sleeps.append, clock=lambda: 0
        )
        self.assertEqual(found, "build-1")
        self.assertEqual(sleeps, [30, 30])

    def test_wait_for_gives_up_after_timeout(self) -> None:
        ticks = iter([0, 0, 40, 80])
        calls: list[int] = []

        def lookup():
            calls.append(1)
            return None

        found = release.wait_for(lookup, timeout=60, interval=30, sleep=lambda _: None, clock=lambda: next(ticks))
        self.assertIsNone(found)
        self.assertEqual(len(calls), 3)

    def test_zero_wait_looks_once(self) -> None:
        calls: list[int] = []

        def lookup():
            calls.append(1)
            return None

        self.assertIsNone(release.wait_for(lookup, timeout=0, sleep=lambda _: self.fail("slept")))
        self.assertEqual(len(calls), 1)


class GitFlowTests(unittest.TestCase):
    def test_cut_promote_and_retarget(self) -> None:
        with tempfile.TemporaryDirectory() as raw:
            root = Path(raw)
            make_repo(root)

            first = release.cmd_cut(root, "main", "2026-09-27")
            self.assertIn("testflight/0.1.1+2", first)
            self.assertEqual(release.parse_version((root / "Version.xcconfig").read_text()), release.Version("0.1.1", 2))
            self.assertEqual(git(root, "rev-parse", "HEAD"), git(root, "rev-parse", "testflight/0.1.1+2^{}"))
            committed = {
                line for line in git(root, "show", "--name-only", "--format=", "HEAD").splitlines() if line
            }
            self.assertEqual(committed, {"CHANGELOG.md", "Version.xcconfig"})
            # First cut has no prior tag, so it keeps the Unreleased manual notes.
            changelog = (root / "CHANGELOG.md").read_text(encoding="utf-8")
            self.assertIn("- Stars stay in sync.", changelog)

            with self.assertRaises(release.ReleaseError):
                release.cmd_cut(root, "main", "2026-09-27")

            release.cmd_promote(root, retarget=False)
            self.assertEqual(
                git(root, "rev-parse", "v0.1.1^{}"),
                git(root, "rev-parse", "testflight/0.1.1+2^{}"),
            )

            PR_BODIES[10] = notes_body("Fix playback on cold start")
            merge_pr(
                root,
                10,
                "fix/playback",
                "Fix playback on cold start",
                {"feature.txt": "play\n"},
            )

            release.cmd_cut(root, "main", "2026-09-28")
            changelog = (root / "CHANGELOG.md").read_text(encoding="utf-8")
            self.assertIn("## [0.1.1+3] - 2026-09-28", changelog)
            self.assertIn("- Fix playback on cold start.", changelog)
            with self.assertRaises(release.ReleaseError):
                release.cmd_promote(root, retarget=False)
            moved = release.cmd_promote(root, retarget=True)
            self.assertIn("--force", moved)
            self.assertEqual(
                git(root, "rev-parse", "v0.1.1^{}"),
                git(root, "rev-parse", "testflight/0.1.1+3^{}"),
            )

    def test_cut_notes_come_from_release_notes_with_minor_fixes_grouped(self) -> None:
        with tempfile.TemporaryDirectory() as raw:
            root = Path(raw)
            make_repo(root)
            release.cmd_cut(root, "main", "2026-09-27")

            PR_BODIES.update({
                20: notes_body("See where a title is streaming, right on its page", "Minor: Posters load faster"),
                21: notes_body("Minor: The genre filter remembers your pick."),
                22: notes_body("None"),
            })
            merge_pr(root, 20, "feature/streaming", "Show streaming logos on detail", {"a.txt": "a\n"})
            # Direct-to-main noise must not appear in the changelog.
            (root / "b.txt").write_text("b\n", encoding="utf-8")
            subprocess.run(["git", "add", "b.txt"], cwd=root, check=True)
            subprocess.run(
                ["git", "commit", "-m", "Update project.pbxproj"],
                cwd=root,
                check=True,
                capture_output=True,
            )
            merge_pr(root, 21, "fix/genres", "Persist genre filter in UserDefaults", {"c.txt": "c\n"})
            merge_pr(root, 22, "ci/cache", "Cache DerivedData in CI", {"d.txt": "d\n"})
            merge_pr(root, 23, "old/template", "Refactor ImageLoader", {"e.txt": "e\n"})

            collected = release.collect_cut_notes(root, (root / "CHANGELOG.md").read_text(encoding="utf-8"))
            self.assertEqual(collected.since, "testflight/0.1.1+2")
            expected = (
                "- See where a title is streaming, right on its page.\n"
                "- Bug fixes and other improvements:\n"
                "  - Posters load faster.\n"
                "  - The genre filter remembers your pick."
            )
            self.assertEqual(collected.notes, expected)
            self.assertEqual(collected.missing, ["#23 Refactor ImageLoader."])

            output = release.cmd_cut(root, "main", "2026-10-01")
            self.assertIn("#23 Refactor ImageLoader.", output)
            changelog = (root / "CHANGELOG.md").read_text(encoding="utf-8")
            self.assertIn("## [0.1.1+3] - 2026-10-01\n\n" + expected, changelog)
            for internal in ("Update project.pbxproj", "UserDefaults", "DerivedData", "ImageLoader"):
                self.assertNotIn(internal, changelog)
            _, body, _ = release.split_unreleased(changelog)
            self.assertEqual(release.meaningful_notes(body), "")

    def test_cut_refuses_a_dirty_tree_and_the_wrong_branch(self) -> None:
        with tempfile.TemporaryDirectory() as raw:
            root = Path(raw)
            make_repo(root)
            (root / "notes.txt").write_text("dirty\n", encoding="utf-8")
            with self.assertRaises(release.ReleaseError):
                release.cmd_cut(root, "main", "2026-09-27")
            self.assertEqual(release.parse_version((root / "Version.xcconfig").read_text()).build, 1)

            subprocess.run(["git", "checkout", "-b", "feature"], cwd=root, check=True, capture_output=True)
            (root / "notes.txt").unlink()
            with self.assertRaises(release.ReleaseError):
                release.cmd_cut(root, "main", "2026-09-27")
            release.cmd_cut(root, "feature", "2026-09-27")
            self.assertEqual(release.parse_version((root / "Version.xcconfig").read_text()).build, 2)


class ReleaseMediaTests(unittest.TestCase):
    """The `media` command and the media step after `promote`."""

    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)

    def add_output(self) -> None:
        (self.root / "marketing" / "output" / "appstore").mkdir(parents=True)

    def test_media_after_promote_skips_without_output(self) -> None:
        message = release.media_after_promote(self.root, run=self.fail)
        self.assertIn("Skipped App Store media", message)
        self.assertIn("before you submit", message)

    def test_media_after_promote_applies_the_sync(self) -> None:
        self.add_output()
        applied: list[bool] = []

        def sync(root, apply, log, marketing=None):
            applied.append(apply)
            return "Synced 2 change(s) to App Store Connect.\n"

        self.assertIn("Synced 2", release.media_after_promote(self.root, run=sync))
        self.assertEqual(applied, [True])

    def test_media_failure_stops_promote(self) -> None:
        self.add_output()

        def boom(root, apply, log, marketing=None):
            raise release.ReleaseError("App Store Connect's version in preparation is 1.0, not 0.1.1.")

        with self.assertRaises(release.ReleaseError) as caught:
            release.media_after_promote(self.root, run=boom)
        self.assertIn("1.0, not 0.1.1", str(caught.exception))
        self.assertIn("rerun promote", str(caught.exception))

    def test_unexpected_media_error_also_stops_promote(self) -> None:
        self.add_output()

        def boom(root, apply, log, marketing=None):
            raise KeyError("id")

        with self.assertRaises(release.ReleaseError) as caught:
            release.media_after_promote(self.root, run=boom)
        self.assertIsInstance(caught.exception.__cause__, KeyError)

    def test_promote_syncs_media_and_cut_does_not(self) -> None:
        out = io.StringIO()
        with (
            mock.patch.object(release, "cmd_cut", return_value="cut\n"),
            mock.patch.object(release, "cmd_promote", return_value="promoted\n"),
            mock.patch.object(release, "media_after_promote", return_value="media\n") as media,
            redirect_stdout(out),
        ):
            self.assertEqual(release.main(["cut"]), 0)
            media.assert_not_called()
            self.assertEqual(release.main(["promote"]), 0)
            self.assertEqual(media.call_count, 1)
            self.assertEqual(release.main(["promote", "--no-media"]), 0)
            self.assertEqual(media.call_count, 1)
        self.assertEqual(out.getvalue(), "cut\npromoted\nmedia\npromoted\n")

    def test_media_failure_makes_promote_exit_nonzero(self) -> None:
        out, err = io.StringIO(), io.StringIO()
        failure = release.ReleaseError("App Store media did not finish: offline")
        with (
            mock.patch.object(release, "cmd_promote", return_value="promoted\n"),
            mock.patch.object(release, "media_after_promote", side_effect=failure),
            redirect_stdout(out),
            redirect_stderr(err),
        ):
            self.assertEqual(release.main(["promote"]), 1)
        self.assertEqual(out.getvalue(), "promoted\n")
        self.assertIn("App Store media did not finish", err.getvalue())

    def test_no_media_switch_is_on_promote_not_cut(self) -> None:
        parser = release.build_parser()
        self.assertTrue(parser.parse_args(["promote", "--no-media"]).no_media)
        self.assertFalse(parser.parse_args(["promote"]).no_media)
        with redirect_stderr(io.StringIO()), self.assertRaises(SystemExit):
            parser.parse_args(["cut", "--no-media"])
        args = parser.parse_args(["media"])
        self.assertFalse(args.apply)
        self.assertEqual(args.appearance, "dark")


STORE_COPY = {
    "name": "Silver Screen",
    "subtitle": "Track & rate movies and TV",
    "promotionalText": "Rate what you watch.",
    "description": "Keeps track of what you watch.\n\nThis product uses the TMDB API but is not endorsed or certified by TMDB.",
    "keywords": ["watchlist", "film"],
    "whatsNew": "Watch guides.\n• Bug fixes and other improvements",
    "reviewNotes": "Watch guides are in Browse.",
}


class FakeSubmitClient:
    """Records App Store Connect writes; reads return a processed build and a version."""

    def __init__(self, build_state: str = "VALID") -> None:
        self.build_state = build_state
        self.calls: list[tuple] = []

    def app_id(self):
        return "app"

    def find_build_id(self, app_id, version, build):
        return f"build-{build}"

    def build_processing_state(self, build_id):
        return self.build_state

    def app_store_version_id(self, app_id, marketing):
        return "ver"

    def version_localization_id(self, version_id, locale="en-US"):
        return "loc"

    def editable_app_info_id(self, app_id):
        return "info"

    def __getattr__(self, name):
        def record(*args, **kwargs):
            self.calls.append((name, args, kwargs))
            return True
        return record


class SubmitTests(unittest.TestCase):
    def setUp(self) -> None:
        import marketing

        self.marketing = marketing
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        make_repo(self.root)
        (self.root / "SilverScreen").mkdir()
        (self.root / "SilverScreen" / "App.swift").write_text("// app\n", encoding="utf-8")
        (self.root / "marketing").mkdir()
        self.write_titles(STORE_COPY)
        subprocess.run(["git", "add", "."], cwd=self.root, check=True)
        subprocess.run(["git", "commit", "-m", "app"], cwd=self.root, check=True, capture_output=True)
        release.cmd_cut(self.root, "main", "2026-12-01")
        self.stamp()
        self.media_calls: list[str] = []

    def tearDown(self) -> None:
        self.tmp.cleanup()

    def write_titles(self, metadata: dict) -> None:
        config = {"shots": [{"id": "browse"}], "metadata": metadata}
        (self.root / "marketing" / "titles.json").write_text(json.dumps(config), encoding="utf-8")

    def stamp(self, app_tree: str | None = None, unconfirmed=None) -> None:
        output = self.root / "marketing" / "output"
        (output / "appstore").mkdir(parents=True, exist_ok=True)
        config = json.loads((self.root / "marketing" / "titles.json").read_text(encoding="utf-8"))
        tree = app_tree or git(self.root, "rev-parse", "testflight/0.1.1+2:SilverScreen")
        stamp = {
            "commit": "abc1234",
            "appTree": tree,
            "appDirty": False,
            "config": self.marketing.media_config_digest(config),
            "unconfirmed": unconfirmed if unconfirmed is not None else [],
        }
        if unconfirmed == "absent":
            del stamp["unconfirmed"]
        (output / self.marketing.STAMP).write_text(json.dumps(stamp), encoding="utf-8")

    def media(self, root, apply, log, marketing=None):
        self.media_calls.append(marketing)
        return "Synced media.\n"

    def submit(self, client, rollout="phased", **kwargs):
        return release.cmd_submit(self.root, 2, rollout, client=client, log=lambda _: None, media=self.media, **kwargs)

    def test_dry_run_checks_and_changes_nothing(self) -> None:
        client = FakeSubmitClient()
        output = self.submit(client, dry_run=True)
        self.assertIn("Preflight passed", output)
        self.assertIn("7-day phased release", output)
        self.assertEqual(client.calls, [])
        self.assertEqual(self.media_calls, [])
        self.assertIsNone(release.tag_commit(self.root, "v0.1.1"))

    def test_phased_submit_tags_syncs_and_submits_in_order(self) -> None:
        client = FakeSubmitClient()
        output = self.submit(client)
        self.assertIn("git push origin v0.1.1", output)
        self.assertEqual(release.tag_commit(self.root, "v0.1.1"), release.tag_commit(self.root, "testflight/0.1.1+2"))
        self.assertEqual(self.media_calls, ["0.1.1"])
        names = [call[0] for call in client.calls]
        self.assertEqual(
            names,
            [
                "set_version_localization",
                "set_app_info_localization",
                "attach_build",
                "set_release_type",
                "plan_phased_release",
                "set_review_notes",
                "submit_for_review",
            ],
        )
        calls = {call[0]: call for call in client.calls}
        self.assertEqual(calls["set_version_localization"][1][1]["whatsNew"], STORE_COPY["whatsNew"])
        self.assertEqual(calls["attach_build"][1], ("ver", "build-2"))
        self.assertEqual(calls["set_release_type"][1], ("ver", "AFTER_APPROVAL"))
        self.assertEqual(calls["plan_phased_release"][2], {"phased": True})
        self.assertEqual(calls["set_review_notes"][1], ("ver", "Watch guides are in Browse."))

    def test_manual_rollout_holds_release_without_phasing(self) -> None:
        client = FakeSubmitClient()
        self.submit(client, rollout="manual")
        calls = {call[0]: call for call in client.calls}
        self.assertEqual(calls["set_release_type"][1], ("ver", "MANUAL"))
        self.assertEqual(calls["plan_phased_release"][2], {"phased": False})

    def test_rollout_has_no_default(self) -> None:
        with self.assertRaises(SystemExit), redirect_stderr(io.StringIO()):
            release.build_parser().parse_args(["submit", "--build", "2"])
        with self.assertRaises(release.ReleaseError):
            self.submit(FakeSubmitClient(), rollout="soon")

    def test_preflight_lists_every_problem_and_tags_nothing(self) -> None:
        # The last App Store version shipped this same What's New.
        subprocess.run(["git", "tag", "-a", "v0.1.0", "-m", "old", "HEAD"], cwd=self.root, check=True)
        self.stamp(app_tree="0" * 40)
        with self.assertRaises(release.ReleaseError) as caught:
            self.submit(FakeSubmitClient(build_state="PROCESSING"))
        message = str(caught.exception)
        self.assertIn("app code differs from this build", message)
        self.assertIn("same as v0.1.0", message)
        self.assertIn("PROCESSING", message)
        self.assertIsNone(release.tag_commit(self.root, "v0.1.1"))
        self.assertEqual(self.media_calls, [])

    def test_missing_stamp_or_changed_titles_blocks_unless_accepted(self) -> None:
        (self.root / "marketing" / "output" / self.marketing.STAMP).unlink()
        with self.assertRaises(release.ReleaseError) as caught:
            self.submit(FakeSubmitClient(), dry_run=True)
        self.assertIn("no render stamp", str(caught.exception))
        self.assertIn("Preflight passed", self.submit(FakeSubmitClient(), dry_run=True, accept_media=True))

        self.stamp()
        self.write_titles({**STORE_COPY})
        config = json.loads((self.root / "marketing" / "titles.json").read_text(encoding="utf-8"))
        config["shots"].append({"id": "new"})
        (self.root / "marketing" / "titles.json").write_text(json.dumps(config), encoding="utf-8")
        with self.assertRaises(release.ReleaseError) as caught:
            self.submit(FakeSubmitClient(), dry_run=True)
        self.assertIn("titles.json changed since the last refresh", str(caught.exception))

    def test_screenshots_with_unloaded_images_block_submit(self) -> None:
        self.stamp(unconfirmed=["ipad/dark/best-picture", "duo/dark/browse"])
        with self.assertRaises(release.ReleaseError) as caught:
            self.submit(FakeSubmitClient(), dry_run=True)
        message = str(caught.exception)
        self.assertIn("ipad/dark/best-picture", message)
        # The inner Duo set isn't uploaded, so it doesn't block.
        self.assertNotIn("duo/dark/browse", message)

        self.stamp(unconfirmed="absent")
        with self.assertRaises(release.ReleaseError) as caught:
            self.submit(FakeSubmitClient(), dry_run=True)
        self.assertIn("predates the loaded-image check", str(caught.exception))

        self.stamp(unconfirmed=["duo/light/series"])
        self.assertIn("Preflight passed", self.submit(FakeSubmitClient(), dry_run=True))

    def test_promote_by_build_tags_from_main_without_checkout(self) -> None:
        merge_pr(self.root, 30, "feature/next", "Next thing", {"next.txt": "n\n"})
        output = release.cmd_promote(self.root, retarget=False, build=2)
        self.assertIn("v0.1.1", output)
        self.assertEqual(release.current_branch(self.root), "main")
        self.assertEqual(release.tag_commit(self.root, "v0.1.1"), release.tag_commit(self.root, "testflight/0.1.1+2"))


if __name__ == "__main__":
    unittest.main()
