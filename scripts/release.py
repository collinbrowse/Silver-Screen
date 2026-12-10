#!/usr/bin/env python3
"""Versions, tags, and archives for dev, TestFlight, and the App Store.

Version.xcconfig is the only shipping version. Dev runs do not advance it.
`cut` commits the next build, fills CHANGELOG.md from merged PRs' Release Notes
since the latest ancestor testflight/* tag, and tags
testflight/<marketing>+<build>. `promote` puts v<marketing> on that same
commit so the App Store submission is the binary already on TestFlight.
`media` (which `promote` also runs) uploads marketing/output to App Store Connect.

Run from the repo root: python3 scripts/release.py status
"""

from __future__ import annotations

import argparse
import json
import os
import plistlib
import re
import shutil
import subprocess
import sys
import time
from dataclasses import dataclass
from pathlib import Path
from urllib.parse import urlparse

PROD_BUNDLE_ID = "com.collinbrowse.thesilverscreen"
DEV_BUNDLE_ID = "com.collinbrowse.thesilverscreen.dev"
PROD_DISPLAY_NAME = "Silver Screen"
DEV_DISPLAY_NAME = "Silver Dev"
# TMDBBaseURL pointing anywhere else is the worker/ proxy, which holds the token.
TMDB_API_HOST = "api.themoviedb.org"

APP_BUNDLE_IDS = frozenset({PROD_BUNDLE_ID, DEV_BUNDLE_ID})

# Bundle id → home-screen name. Release (TestFlight / App Store) must never
# inherit Debug's .dev id or "Silver Dev" label.
CHANNEL_BRANDING = {
    DEV_BUNDLE_ID: DEV_DISPLAY_NAME,
    PROD_BUNDLE_ID: PROD_DISPLAY_NAME,
}

# Configuration name → which channel that Xcode configuration must be.
CHANNEL_BY_CONFIGURATION = {
    "Debug": DEV_BUNDLE_ID,
    "Release": PROD_BUNDLE_ID,
}

MARKETING_RE = re.compile(r"^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$")
BUILD_RE = re.compile(r"^[1-9]\d*$")
SETTING_RE = re.compile(r"^(?P<key>MARKETING_VERSION|CURRENT_PROJECT_VERSION)\s*=\s*(?P<value>.+?)\s*$", re.M)


class ReleaseError(Exception):
    """A release step the caller can fix. Printed as the command's error."""


@dataclass(frozen=True)
class Version:
    """Marketing version plus the upload counter those two channels share."""

    marketing: str
    build: int

    @property
    def testflight_tag(self) -> str:
        return f"testflight/{self.marketing}+{self.build}"

    @property
    def appstore_tag(self) -> str:
        return f"v{self.marketing}"

    def label(self) -> str:
        return f"{self.marketing} ({self.build})"


def parse_version(text: str) -> Version:
    """Read both settings. A missing or malformed value is a release error."""
    found = {match.group("key"): match.group("value") for match in SETTING_RE.finditer(text)}
    marketing = found.get("MARKETING_VERSION", "")
    build = found.get("CURRENT_PROJECT_VERSION", "")
    if not MARKETING_RE.fullmatch(marketing):
        raise ReleaseError(
            f"MARKETING_VERSION must be major.minor.patch (three integers). Found {marketing!r}."
        )
    if not BUILD_RE.fullmatch(build):
        raise ReleaseError(
            f"CURRENT_PROJECT_VERSION must be a positive integer. Found {build!r}."
        )
    return Version(marketing, int(build))


def replace_setting(text: str, key: str, value: str) -> str:
    pattern = re.compile(rf"^({re.escape(key)}\s*=\s*)(.+?)\s*$", re.M)
    updated, count = pattern.subn(rf"\g<1>{value}", text, count=1)
    if count != 1:
        raise ReleaseError(f"Version.xcconfig is missing {key}.")
    return updated


def render_version(text: str, version: Version) -> str:
    updated = replace_setting(text, "MARKETING_VERSION", version.marketing)
    return replace_setting(updated, "CURRENT_PROJECT_VERSION", str(version.build))


def bump_marketing(version: Version, kind: str) -> Version:
    """Advance major, minor, or patch. The build counter stays where it is."""
    major, minor, patch = (int(part) for part in version.marketing.split("."))
    if kind == "patch":
        marketing = f"{major}.{minor}.{patch + 1}"
    elif kind == "minor":
        marketing = f"{major}.{minor + 1}.0"
    elif kind == "major":
        marketing = f"{major + 1}.0.0"
    else:
        raise ReleaseError(f"Unknown bump {kind!r}. Use patch, minor, or major.")
    return Version(marketing, version.build)


def next_build(version: Version) -> Version:
    return Version(version.marketing, version.build + 1)


def split_unreleased(text: str) -> tuple[str, str, str]:
    """Split a changelog into (through the Unreleased header, its body, the rest)."""
    lines = text.splitlines(keepends=True)
    start = next((i for i, line in enumerate(lines) if line.startswith("## [Unreleased]")), None)
    if start is None:
        raise ReleaseError("CHANGELOG.md needs a ## [Unreleased] section.")
    end = next((j for j in range(start + 1, len(lines)) if lines[j].startswith("## ")), len(lines))
    before = "".join(lines[: start + 1])
    body = "".join(lines[start + 1 : end])
    after = "".join(lines[end:])
    return before, body, after


def meaningful_notes(body: str) -> str:
    """Drop blank lines and whole-line HTML comments. What remains is the cut note."""
    kept: list[str] = []
    for line in body.splitlines():
        stripped = line.strip()
        if not stripped or (stripped.startswith("<!--") and stripped.endswith("-->")):
            continue
        kept.append(line.rstrip())
    return "\n".join(kept).strip()


# GitHub merge commit: "Merge pull request #26 from owner/branch"
_PR_MERGE_SUBJECT = re.compile(r"^Merge pull request #(\d+) from \S+")
# Squash merge on main: "Feature title (#26)"
_PR_SQUASH_SUBJECT = re.compile(r"^(?P<title>.+?)\s*\(#(?P<number>\d+)\)\s*$")


def ensure_sentence(text: str) -> str:
    """Trim and add a trailing period when the summary has none."""
    line = text.strip()
    if line and not line.endswith("."):
        line += "."
    return line


def format_note_bullet(summary: str) -> str:
    """Turn a feature summary into a changelog bullet."""
    return f"- {ensure_sentence(summary)}"


def pr_summary_from_commit(subject: str, body: str) -> str | None:
    """PR title for a merge/squash into main, or None for ordinary commits.

    Merge commits use the first body line (GitHub stores the PR title there).
    Squash merges use the subject with the trailing (#N) removed. Branch-sync
    merges and small direct commits are ignored so the changelog stays at
    feature granularity.
    """
    merged = _PR_MERGE_SUBJECT.match(subject.strip())
    if merged:
        for line in body.splitlines():
            stripped = line.strip()
            if not stripped or stripped.lower().startswith("co-authored-by:"):
                continue
            return ensure_sentence(stripped)
        return ensure_sentence(f"Pull request #{merged.group(1)}")

    squashed = _PR_SQUASH_SUBJECT.match(subject.strip())
    if squashed:
        return ensure_sentence(squashed.group("title"))
    return None


def pr_number_from_commit(subject: str) -> int | None:
    """PR number of a merge or squash commit on main, else None."""
    merged = _PR_MERGE_SUBJECT.match(subject.strip())
    if merged:
        return int(merged.group(1))
    squashed = _PR_SQUASH_SUBJECT.match(subject.strip())
    if squashed:
        return int(squashed.group("number"))
    return None


# Small fixes and UI tweaks are grouped under this line instead of listed as features.
MINOR_GROUP = "Bug fixes and other improvements"
_RELEASE_NOTES_HEADING = re.compile(r"^##[ \t]+release notes[ \t]*$", re.I | re.M)
_NEXT_HEADING = re.compile(r"^##[ \t]", re.M)
_MINOR_PREFIX = re.compile(r"^minor:\s*", re.I)
_BULLET = re.compile(r"^\s*[-*]\s+(.*\S)\s*$")


def release_notes_section(body: str) -> str | None:
    """Text under a PR body's `## Release Notes` heading, or None without one."""
    heading = _RELEASE_NOTES_HEADING.search(body or "")
    if heading is None:
        return None
    following = _NEXT_HEADING.search(body, heading.end())
    return body[heading.end():following.start() if following else len(body)].strip()


def parse_release_notes(section: str) -> tuple[list[str], list[str]]:
    """(highlights, minor) bullets from a Release Notes section. `None` gives neither.

    Only bullet lines count, so explanatory prose in the section is not shipped.
    A bullet starting `Minor:` is a small fix or tweak for the grouped line.
    """
    highlights: list[str] = []
    minor: list[str] = []
    for line in section.splitlines():
        bullet = _BULLET.match(line)
        if not bullet:
            continue
        text = bullet.group(1).strip()
        if text.rstrip(".").casefold() == "none":
            continue
        if _MINOR_PREFIX.match(text):
            stripped = _MINOR_PREFIX.sub("", text).strip()
            if stripped:
                minor.append(ensure_sentence(stripped))
        else:
            highlights.append(ensure_sentence(text))
    return highlights, minor


def format_release_notes(highlights: list[str], minor: list[str]) -> str:
    """User-facing bullets: each highlight, then small fixes grouped under one line.

    Repeated bullets (a weekly awards refresh, say) appear once.
    """
    highlights = list(dict.fromkeys(highlights))
    minor = [item for item in dict.fromkeys(minor) if item not in highlights]
    lines = [format_note_bullet(item) for item in highlights]
    if minor:
        lines.append(f"- {MINOR_GROUP}:")
        lines += [f"  - {ensure_sentence(item)}" for item in minor]
    return "\n".join(lines)


def fetch_pr_body(root: Path, number: int) -> str | None:
    """A PR's description from GitHub via gh, or None when gh can't read it."""
    try:
        result = subprocess.run(
            ["gh", "pr", "view", str(number), "--json", "body", "-q", ".body"],
            cwd=root,
            check=False,
            capture_output=True,
            text=True,
            timeout=30,
        )
    except (OSError, subprocess.TimeoutExpired):
        return None
    return result.stdout if result.returncode == 0 else None


def format_pr_notes(summaries: list[str]) -> str:
    """Bullet list from PR summaries, oldest first."""
    return "\n".join(format_note_bullet(summary) for summary in summaries if summary.strip())


def changelog_after_cut(text: str, version: Version, today: str, notes: str) -> tuple[str, str]:
    """Write notes under version+build and clear Unreleased. Returns (changelog, notes)."""
    before, _, after = split_unreleased(text)
    cleaned = notes.strip() or "- No notes recorded."
    section = f"## [{version.marketing}+{version.build}] - {today}\n\n{cleaned}\n\n"
    updated = before.rstrip("\n") + "\n\n" + section + after.lstrip("\n")
    if not updated.endswith("\n"):
        updated += "\n"
    return updated, cleaned


def notes_for_version(text: str, version: Version) -> str:
    """Body under `## [marketing+build]` for TestFlight / App Store copy."""
    header = f"## [{version.marketing}+{version.build}]"
    lines = text.splitlines()
    start = next((i for i, line in enumerate(lines) if line.startswith(header)), None)
    if start is None:
        raise ReleaseError(f"CHANGELOG.md has no section {header}.")
    end = next((j for j in range(start + 1, len(lines)) if lines[j].startswith("## ")), len(lines))
    body = "\n".join(lines[start + 1 : end]).strip()
    if not body:
        raise ReleaseError(f"CHANGELOG.md section {header} is empty.")
    return body


def _brace_block(text: str, open_index: int) -> str:
    depth = 0
    for index in range(open_index, len(text)):
        char = text[index]
        if char == "{":
            depth += 1
        elif char == "}":
            depth -= 1
            if depth == 0:
                return text[open_index : index + 1]
    raise ReleaseError("project.pbxproj has an unclosed build configuration.")


def configuration_bodies(text: str) -> list[str]:
    bodies: list[str] = []
    needle = "isa = XCBuildConfiguration;"
    start = 0
    while True:
        found = text.find(needle, start)
        if found < 0:
            break
        brace = text.rfind("{", 0, found)
        if brace < 0:
            raise ReleaseError("project.pbxproj has a build configuration without an opening brace.")
        bodies.append(_brace_block(text, brace))
        start = found + len(needle)
    return bodies


def _bundle_identifier(body: str) -> str | None:
    match = re.search(r"PRODUCT_BUNDLE_IDENTIFIER = ([^;]+);", body)
    if not match:
        return None
    return match.group(1).strip().strip('"')


def _display_name(body: str) -> str | None:
    match = re.search(
        r'INFOPLIST_KEY_CFBundleDisplayName\s*=\s*(?:"([^"]*)"|([^;]+));',
        body,
    )
    if not match:
        return None
    return (match.group(1) if match.group(1) is not None else match.group(2)).strip()


def _configuration_name(body: str) -> str | None:
    match = re.search(r"^\s*name\s*=\s*([^;]+);", body, re.M)
    if not match:
        return None
    return match.group(1).strip().strip('"')


def version_overrides(pbxproj: str) -> list[str]:
    """App-target settings that would shadow Version.xcconfig.

    Both bundle ids must exist: Debug is the dev app, Release is the
    TestFlight and App Store app. Test targets are ignored.
    """
    problems: list[str] = []
    found: set[str] = set()
    for body in configuration_bodies(pbxproj):
        identifier = _bundle_identifier(body)
        if identifier not in APP_BUNDLE_IDS:
            continue
        found.add(identifier)
        for key in ("MARKETING_VERSION", "CURRENT_PROJECT_VERSION"):
            if re.search(rf"^\s*{key}\s*=", body, re.M):
                problems.append(
                    f"{identifier} sets {key} in project.pbxproj. "
                    "Set it in Version.xcconfig only."
                )
    missing = APP_BUNDLE_IDS - found
    if missing:
        problems.append(
            "project.pbxproj is missing the app bundle id " + ", ".join(sorted(missing)) + "."
        )
    return problems


def channel_branding(pbxproj: str) -> list[str]:
    """Keep Debug (Silver Dev) from contaminating TestFlight / App Store.

    Release archives use the shipping bundle id and "Silver Screen". Debug runs
    use the .dev id and "Silver Dev". A swapped name or id is a hard failure so
    a TestFlight build cannot install as Silver Dev.
    """
    problems: list[str] = []
    for body in configuration_bodies(pbxproj):
        identifier = _bundle_identifier(body)
        if identifier not in APP_BUNDLE_IDS:
            continue
        config = _configuration_name(body) or "(unknown)"
        expected_id = CHANNEL_BY_CONFIGURATION.get(config)
        if expected_id is not None and identifier != expected_id:
            problems.append(
                f"{config} app configuration uses bundle id {identifier}. "
                f"It must be {expected_id}."
            )
        expected_name = CHANNEL_BRANDING[identifier]
        display = _display_name(body)
        if display is None:
            problems.append(
                f"{config} ({identifier}) is missing INFOPLIST_KEY_CFBundleDisplayName. "
                f"It must be {expected_name!r}."
            )
        elif display != expected_name:
            problems.append(
                f"{config} ({identifier}) display name is {display!r}. "
                f"It must be {expected_name!r}."
            )
    return problems


def collect_problems(root: Path) -> list[str]:
    """File-level release invariants. Empty means `check` passes."""
    problems: list[str] = []

    version_path = root / "Version.xcconfig"
    if not version_path.is_file():
        problems.append("Version.xcconfig is missing.")
    else:
        try:
            parse_version(version_path.read_text(encoding="utf-8"))
        except ReleaseError as error:
            problems.append(str(error))

    changelog = root / "CHANGELOG.md"
    if not changelog.is_file():
        problems.append("CHANGELOG.md is missing.")
    else:
        try:
            split_unreleased(changelog.read_text(encoding="utf-8"))
        except ReleaseError as error:
            problems.append(str(error))

    config = root / "Config.xcconfig"
    if not config.is_file():
        problems.append("Config.xcconfig is missing.")
    elif not re.search(r'#include\s+"Version\.xcconfig"', config.read_text(encoding="utf-8")):
        problems.append('Config.xcconfig must #include "Version.xcconfig".')

    pbxproj = root / "SilverScreen.xcodeproj" / "project.pbxproj"
    if not pbxproj.is_file():
        problems.append("SilverScreen.xcodeproj/project.pbxproj is missing.")
        return problems

    project = pbxproj.read_text(encoding="utf-8")
    problems.extend(version_overrides(project))
    problems.extend(channel_branding(project))
    teams = set(re.findall(r"DEVELOPMENT_TEAM = ([A-Z0-9]+);", project))

    export_path = root / "distribution" / "ExportOptions.plist"
    if not export_path.is_file():
        problems.append("distribution/ExportOptions.plist is missing.")
        return problems

    with export_path.open("rb") as handle:
        export = plistlib.load(handle)
    team = export.get("teamID")
    if teams and team not in teams:
        problems.append(
            f"ExportOptions teamID {team} does not match DEVELOPMENT_TEAM "
            f"({', '.join(sorted(teams))})."
        )
    if export.get("manageAppVersionAndBuildNumber") is not False:
        problems.append(
            "ExportOptions must set manageAppVersionAndBuildNumber to false "
            "so export keeps Version.xcconfig."
        )
    if export.get("method") != "app-store-connect":
        problems.append("ExportOptions method must be app-store-connect.")
    return problems


def git(root: Path, *args: str, check: bool = True) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        ["git", *args],
        cwd=root,
        text=True,
        capture_output=True,
        check=check,
    )


def current_branch(root: Path) -> str:
    return git(root, "rev-parse", "--abbrev-ref", "HEAD").stdout.strip()


def head_commit(root: Path) -> str:
    return git(root, "rev-parse", "HEAD").stdout.strip()


def tag_commit(root: Path, tag: str) -> str | None:
    """Commit an annotated tag points at, or None when the tag is absent."""
    result = git(root, "rev-parse", "--verify", f"{tag}^{{}}", check=False)
    if result.returncode != 0:
        return None
    return result.stdout.strip()


def ensure_clean(root: Path) -> None:
    status = git(root, "status", "--porcelain").stdout
    if status.strip():
        raise ReleaseError("Commit or stash local changes first.\n" + status.rstrip())


def ensure_testflight_head(root: Path, version: Version) -> str:
    """HEAD is the cut commit for this version and build. Returns that SHA."""
    tagged = tag_commit(root, version.testflight_tag)
    head = head_commit(root)
    if tagged is None:
        raise ReleaseError(
            f"Tag {version.testflight_tag} does not exist. Run cut before archive or promote."
        )
    if tagged != head:
        raise ReleaseError(
            f"HEAD is {head[:7]}, and {version.testflight_tag} is {tagged[:7]}. "
            f"Check out the tag: git checkout {version.testflight_tag}"
        )
    return head


def version_at(root: Path, rev: str) -> Version:
    show = git(root, "show", f"{rev}:Version.xcconfig")
    return parse_version(show.stdout)


def build_tag(root: Path, build: int) -> tuple[Version, str]:
    """(version, commit) of the TestFlight cut for `build`, from its tag."""
    tags = recent_tags(root, f"testflight/*+{build}")
    if not tags:
        raise ReleaseError(f"No testflight/*+{build} tag. Pass a build that was cut.")
    commit = tag_commit(root, tags[0])
    version = version_at(root, tags[0])
    if commit is None or version.build != build:
        raise ReleaseError(f"{tags[0]} does not hold build {build} in Version.xcconfig.")
    return version, commit


def recent_tags(root: Path, pattern: str) -> list[str]:
    result = git(root, "tag", "-l", pattern, "--sort=-creatordate")
    return [line for line in result.stdout.splitlines() if line]


def last_release_tag(root: Path) -> str | None:
    """Newest testflight/* tag that is an ancestor of HEAD, or None."""
    for tag in recent_tags(root, "testflight/*"):
        result = git(root, "merge-base", "--is-ancestor", f"{tag}^{{}}", "HEAD", check=False)
        if result.returncode == 0:
            return tag
    return None


def pr_summaries_since(root: Path, since: str | None) -> list[str]:
    """PR titles merged into this branch since the last release, oldest first.

    Walks first-parent history so only landings on main (or the cut branch)
    count. Ordinary commits inside a PR are skipped. With no prior release
    tag, returns an empty list so the first cut does not invent history.
    """
    if since is None:
        return []
    log = git(
        root,
        "log",
        "--reverse",
        "--first-parent",
        "--format=%s%x00%b%x00",
        f"{since}..HEAD",
    )
    parts = log.stdout.split("\0")
    while parts and parts[-1] == "":
        parts.pop()
    summaries: list[str] = []
    for index in range(0, len(parts), 2):
        subject = parts[index]
        body = parts[index + 1] if index + 1 < len(parts) else ""
        summary = pr_summary_from_commit(subject, body)
        if summary:
            summaries.append(summary)
    return summaries


def merged_prs_since(root: Path, since: str | None) -> list[tuple[int | None, str]]:
    """(number, title) of each PR merged since the last release, oldest first."""
    if since is None:
        return []
    log = git(
        root,
        "log",
        "--reverse",
        "--first-parent",
        "--format=%s%x00%b%x00",
        f"{since}..HEAD",
    )
    parts = log.stdout.split("\0")
    while parts and parts[-1] == "":
        parts.pop()
    merged: list[tuple[int | None, str]] = []
    for index in range(0, len(parts), 2):
        subject = parts[index]
        body = parts[index + 1] if index + 1 < len(parts) else ""
        summary = pr_summary_from_commit(subject, body)
        if summary:
            merged.append((pr_number_from_commit(subject), summary))
    return merged


@dataclass
class CutNotes:
    """What the next cut will say, and which PRs had no Release Notes to say it with."""
    notes: str
    since: str | None
    missing: list[str]


def collect_cut_notes(root: Path, changelog_text: str) -> CutNotes:
    """User-facing notes for the next cut, from each merged PR's `## Release Notes`.

    Manual Unreleased bullets come first (curated wording, or notes for a PR that
    lacked the section). PRs that said `None` add nothing. A PR whose description has
    no Release Notes, or that gh can't read, is listed in `missing` rather than
    falling back to its title: titles are written for reviewers, not users.
    """
    _, body, _ = split_unreleased(changelog_text)
    manual = meaningful_notes(body)
    since = last_release_tag(root)
    highlights: list[str] = []
    minor: list[str] = []
    missing: list[str] = []
    for number, title in merged_prs_since(root, since):
        section = release_notes_section(fetch_pr_body(root, number) or "") if number else None
        if section is None:
            missing.append(f"#{number} {title}" if number else title)
            continue
        found, small = parse_release_notes(section)
        highlights += found
        minor += small
    parts = [part for part in (manual, format_release_notes(highlights, minor)) if part]
    notes = "\n".join(parts) if parts else "- No notes recorded."
    return CutNotes(notes=notes, since=since, missing=missing)


def resolve_cut_notes(root: Path, changelog_text: str) -> tuple[str, str | None]:
    """(notes, since_tag) for the next cut. See `collect_cut_notes`."""
    collected = collect_cut_notes(root, changelog_text)
    return collected.notes, collected.since


def load_version(root: Path) -> tuple[str, Version]:
    path = root / "Version.xcconfig"
    text = path.read_text(encoding="utf-8")
    return text, parse_version(text)


def render_status(root: Path) -> str:
    _, version = load_version(root)
    upcoming = next_build(version)
    branch = current_branch(root)
    head = head_commit(root)
    lines = [
        f"Version {version.label()}",
        f"Branch {branch}",
        "Dev runs use com.collinbrowse.thesilverscreen.dev and leave this number alone.",
        f"Next TestFlight cut uploads {upcoming.label()} as {upcoming.testflight_tag}.",
    ]

    tagged = tag_commit(root, version.testflight_tag)
    if tagged is None:
        lines.append(f"Build {version.build} has not been cut.")
    elif tagged == head:
        lines.append(f"HEAD is {version.testflight_tag}. Archive this commit.")
    else:
        lines.append(f"{version.testflight_tag} is {tagged[:7]}, not HEAD.")

    store = tag_commit(root, version.appstore_tag)
    if store is None:
        lines.append(f"{version.appstore_tag} is not promoted.")
    elif tagged is not None and store == tagged:
        lines.append(
            f"{version.appstore_tag} is the same commit as {version.testflight_tag}. "
            "Submit that build in App Store Connect."
        )
    else:
        lines.append(f"{version.appstore_tag} is {store[:7]}.")

    testflight_tags = recent_tags(root, "testflight/*")
    store_tags = recent_tags(root, "v*")
    if testflight_tags:
        lines.append("Recent TestFlight tags: " + ", ".join(testflight_tags[:5]))
    if store_tags:
        lines.append("Recent App Store tags: " + ", ".join(store_tags[:5]))
    return "\n".join(lines) + "\n"


def render_notes(root: Path) -> str:
    changelog = (root / "CHANGELOG.md").read_text(encoding="utf-8")
    _, body, _ = split_unreleased(changelog)
    manual = meaningful_notes(body) or "(none)"
    collected = collect_cut_notes(root, changelog)
    if collected.since:
        summaries = pr_summaries_since(root, collected.since)
        pr_lines = "\n".join(f"- {summary}" for summary in summaries) or "(none)"
        since_label = f"Merged PRs since {collected.since}"
    else:
        pr_lines = "(none — no prior testflight/* tag on this history)"
        since_label = "Merged PRs since last release"
    text = (
        f"Next cut notes\n{collected.notes}\n\n"
        f"Unreleased (manual)\n{manual}\n\n"
        f"{since_label}\n{pr_lines}\n"
    )
    return text + missing_notes_warning(collected.missing)


def missing_notes_warning(missing: list[str]) -> str:
    """Tells the person cutting which PRs need a note written under Unreleased."""
    if not missing:
        return ""
    listed = "\n".join(f"  {item}" for item in missing)
    return (
        "\nNo Release Notes section (left out of the notes; add a user-facing bullet "
        f"under ## [Unreleased] if users will notice it):\n{listed}\n"
    )


def require_valid(root: Path) -> None:
    problems = collect_problems(root)
    if problems:
        raise ReleaseError("\n".join(problems))


def cmd_bump(root: Path, kind: str) -> str:
    require_valid(root)
    text, version = load_version(root)
    updated = bump_marketing(version, kind)
    (root / "Version.xcconfig").write_text(render_version(text, updated), encoding="utf-8")
    return (
        f"Marketing version is {updated.marketing}. Build stays {updated.build}.\n"
        f"Commit Version.xcconfig with the work it belongs to. "
        f"The next cut uploads {next_build(updated).label()}.\n"
    )


def cmd_cut(root: Path, branch: str, today: str) -> str:
    """Commit the next build and tag it for TestFlight. Does not push."""
    require_valid(root)
    ensure_clean(root)
    current = current_branch(root)
    if current == "HEAD":
        raise ReleaseError("Cut from a branch. A detached tag already has a build number.")
    if current != branch:
        raise ReleaseError(
            f"On {current}. Cut from {branch}, or pass --branch {current} for a hotfix."
        )

    head = head_commit(root)
    existing = recent_tags(root, "testflight/*")
    for tag in existing:
        if tag_commit(root, tag) == head:
            raise ReleaseError(
                f"HEAD is already {tag}. Archive it, or commit a fix and cut again."
            )

    text, version = load_version(root)
    cut_version = next_build(version)
    if tag_commit(root, cut_version.testflight_tag) is not None:
        raise ReleaseError(f"{cut_version.testflight_tag} already exists.")

    changelog_path = root / "CHANGELOG.md"
    changelog_text = changelog_path.read_text(encoding="utf-8")
    collected = collect_cut_notes(root, changelog_text)
    changelog, notes = changelog_after_cut(changelog_text, cut_version, today, collected.notes)
    (root / "Version.xcconfig").write_text(render_version(text, cut_version), encoding="utf-8")
    changelog_path.write_text(changelog, encoding="utf-8")

    git(root, "add", "--", "Version.xcconfig", "CHANGELOG.md")
    message = (
        f"Cut {cut_version.label()} for TestFlight.\n\n"
        f"Archive this commit and upload it. The tag is {cut_version.testflight_tag}."
    )
    commit = git(root, "commit", "-m", message, check=False)
    if commit.returncode != 0:
        raise ReleaseError(commit.stderr.strip() or "git commit failed.")

    tag_message = f"TestFlight {cut_version.label()}\n\n{notes}"
    tagged = git(root, "tag", "-a", cut_version.testflight_tag, "-m", tag_message, check=False)
    if tagged.returncode != 0:
        raise ReleaseError(tagged.stderr.strip() or "git tag failed.")

    return (
        f"Cut {cut_version.label()} as {cut_version.testflight_tag}.\n"
        f"Push when you are ready:\n"
        f"  git push origin {branch}\n"
        f"  git push origin {cut_version.testflight_tag}\n"
        f"Then archive that commit:\n"
        f"  python3 scripts/release.py archive --upload\n"
    ) + missing_notes_warning(collected.missing)


def cmd_promote(root: Path, retarget: bool, build: int | None = None) -> str:
    """Point the App Store tag at a TestFlight commit. Does not archive.

    With `build`, tags that build's cut commit from wherever you are (main, say).
    Without it, HEAD must be checked out at the current version's TestFlight tag.
    """
    require_valid(root)
    if build is None:
        ensure_clean(root)
        _, version = load_version(root)
        head = ensure_testflight_head(root, version)
    else:
        version, head = build_tag(root, build)
    existing = tag_commit(root, version.appstore_tag)

    if existing == head:
        return (
            f"{version.appstore_tag} already points at this commit. "
            "Submit this build in App Store Connect.\n"
        )

    if existing is not None and not retarget:
        previous = version_at(root, version.appstore_tag)
        raise ReleaseError(
            f"{version.appstore_tag} already points at build {previous.build}. "
            "After a new TestFlight cut of this marketing version, "
            "run promote --retarget."
        )

    if existing is not None:
        previous = version_at(root, version.appstore_tag)
        if version.marketing != previous.marketing or version.build <= previous.build:
            raise ReleaseError(
                f"{version.appstore_tag} is already build {previous.build}. "
                "Retarget only moves it to a newer build of the same marketing version."
            )
        deleted = git(root, "tag", "-d", version.appstore_tag, check=False)
        if deleted.returncode != 0:
            raise ReleaseError(deleted.stderr.strip() or "Could not replace the local tag.")

    message = (
        f"App Store {version.label()}.\n\n"
        f"Same commit as {version.testflight_tag}. "
        "Submit that build in App Store Connect."
    )
    tagged = git(root, "tag", "-a", version.appstore_tag, "-m", message, head, check=False)
    if tagged.returncode != 0:
        raise ReleaseError(tagged.stderr.strip() or "git tag failed.")

    follow = (
        f"Local tag moved. Push it with: git push origin {version.appstore_tag} --force\n"
        if existing is not None
        else f"Push it with: git push origin {version.appstore_tag}\n"
    )
    return (
        f"{version.appstore_tag} is {head[:7]}, the same commit as {version.testflight_tag}.\n"
        + follow
        + "In App Store Connect, select this build and submit it. Do not archive again.\n"
    )


def _run_visible(cmd: list[str], root: Path, env: dict[str, str] | None = None) -> None:
    print("+ " + " ".join(cmd), flush=True)
    result = subprocess.run(cmd, cwd=root, env=env)
    if result.returncode != 0:
        raise ReleaseError(f"Command failed ({result.returncode}).")


def _xcode_auth_args() -> list[str]:
    """Pass ASC API key auth into xcodebuild when credentials are in the environment.

    Enables non-interactive signing on CI (`-allowProvisioningUpdates`).
    """
    key_id = os.environ.get("ASC_KEY_ID", "").strip()
    issuer = os.environ.get("ASC_ISSUER_ID", "").strip()
    key_path = os.environ.get("ASC_KEY_PATH", "").strip()
    if not (key_id and issuer and key_path):
        return []
    path = Path(key_path).expanduser().resolve()
    if not path.is_file():
        raise ReleaseError(f"ASC_KEY_PATH is not a file: {path}")
    return [
        "-authenticationKeyPath",
        str(path),
        "-authenticationKeyID",
        key_id,
        "-authenticationKeyIssuerID",
        issuer,
    ]


def key_path_problem(key_id: str, key_path: str) -> str | None:
    """altool only loads AuthKey_<key id>.p8 from API_PRIVATE_KEYS_DIR. Any other name fails after the archive."""
    if not key_path:
        return None
    expected = f"AuthKey_{key_id}.p8"
    name = Path(key_path).name
    if name != expected:
        return f"ASC_KEY_PATH is {name}. altool needs the key file named {expected}."
    return None


def _upload_command(ipa: Path) -> tuple[list[str], dict[str, str]]:
    key_id = os.environ.get("ASC_KEY_ID", "").strip()
    issuer = os.environ.get("ASC_ISSUER_ID", "").strip()
    missing = [name for name, value in (("ASC_KEY_ID", key_id), ("ASC_ISSUER_ID", issuer)) if not value]
    if missing:
        raise ReleaseError(
            "Set "
            + " and ".join(missing)
            + ". Put AuthKey_<ASC_KEY_ID>.p8 in ~/private_keys, ~/.private_keys, "
            "~/.appstoreconnect/private_keys, or point ASC_KEY_PATH at the file."
        )

    env = os.environ.copy()
    key_path = os.environ.get("ASC_KEY_PATH", "").strip()
    if key_path:
        env["API_PRIVATE_KEYS_DIR"] = str(Path(key_path).expanduser().resolve().parent)

    found = subprocess.run(["xcrun", "--find", "altool"], capture_output=True, text=True)
    if found.returncode == 0:
        command = [
            "xcrun",
            "altool",
            "--upload-app",
            "-f",
            str(ipa),
            "-t",
            "ios",
            "--apiKey",
            key_id,
            "--apiIssuer",
            issuer,
        ]
    else:
        command = [
            "xcrun",
            "iTMSTransporter",
            "-m",
            "upload",
            "-assetFile",
            str(ipa),
            "-apiKey",
            key_id,
            "-apiIssuer",
            issuer,
        ]
    return command, env


UUID_PATTERN = re.compile(r"[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}")


def embedded_config_problems(info: dict) -> list[str]:
    """Secrets the Release binary reads at launch. Empty or truncated values ship a broken app.

    A proxy build (TMDBBaseURL is not TMDB) must not contain the TMDB token. A direct
    build must contain it.

    xcconfig treats `//` as a comment, so an unescaped `https://` DSN is cut to
    `https:` and Sentry silently stays off. The app strips `$()` at runtime.
    """
    problems: list[str] = []
    token = str(info.get("TMDBAccessToken", "")).strip()
    has_token = bool(token) and not token.startswith("$(")
    base_url = str(info.get("TMDBBaseURL", "")).replace("$()", "").strip()
    uses_proxy = bool(base_url) and not base_url.startswith("$(") and urlparse(base_url).hostname != TMDB_API_HOST
    if uses_proxy:
        if not base_url.startswith("https://"):
            problems.append(
                "The archive's TMDBBaseURL is not an https URL. In Secrets.xcconfig write "
                "TMDB_BASE_URL = https:/$()/HOST/3, because xcconfig treats // as a comment."
            )
        if has_token:
            # The proxy holds the token. Shipping it as well defeats the point of the proxy.
            problems.append(
                "The archive calls the TMDB proxy but still contains TMDBAccessToken. "
                "Leave TMDB_ACCESS_TOKEN out of Secrets.xcconfig when TMDB_BASE_URL is the proxy."
            )
    elif not has_token:
        problems.append(
            "The archive has no TMDBAccessToken. Set TMDB_BASE_URL to the TMDB proxy, "
            "or TMDB_ACCESS_TOKEN in Secrets.xcconfig."
        )
    dsn = str(info.get("SentryDSN", "")).replace("$()", "").strip()
    if not (dsn.startswith("https://") and "@" in dsn):
        problems.append(
            "The archive has no usable SentryDSN. In Secrets.xcconfig write "
            "SENTRY_DSN = https:/$()/KEY@HOST/PROJECT, because xcconfig treats // as a comment."
        )
    # Analytics is optional, but a value that is set and not a UUID would silently send nothing.
    app_id = str(info.get("TelemetryDeckAppID", "")).strip()
    if app_id and not app_id.startswith("$(") and not UUID_PATTERN.fullmatch(app_id):
        problems.append(
            "The archive's TelemetryDeckAppID is not a UUID, so analytics would stay off. "
            "Copy the App ID from TelemetryDeck into TELEMETRYDECK_APP_ID, or leave it empty."
        )
    return problems


def _verify_archive(archive: Path, version: Version) -> None:
    info_path = archive / "Products" / "Applications" / "SilverScreen.app" / "Info.plist"
    if not info_path.is_file():
        raise ReleaseError(f"Archive is missing {info_path}.")
    with info_path.open("rb") as handle:
        info = plistlib.load(handle)
    marketing = str(info.get("CFBundleShortVersionString", ""))
    build = str(info.get("CFBundleVersion", ""))
    if marketing != version.marketing or build != str(version.build):
        raise ReleaseError(
            f"The archive is {marketing} ({build}). Version.xcconfig is {version.label()}."
        )
    identifier = str(info.get("CFBundleIdentifier", ""))
    if identifier != PROD_BUNDLE_ID:
        raise ReleaseError(
            f"The archive bundle id is {identifier!r}. "
            f"TestFlight and App Store must be {PROD_BUNDLE_ID!r}."
        )
    display = str(info.get("CFBundleDisplayName") or info.get("CFBundleName") or "")
    if display != PROD_DISPLAY_NAME:
        raise ReleaseError(
            f"The archive display name is {display!r}. "
            f"TestFlight and App Store must be {PROD_DISPLAY_NAME!r}."
        )
    problems = embedded_config_problems(info)
    if problems:
        raise ReleaseError("\n".join(problems))


def cmd_archive(root: Path, upload: bool) -> str:
    """Archive the TestFlight tag's commit and optionally upload the IPA."""
    require_valid(root)
    ensure_clean(root)
    _, version = load_version(root)
    ensure_testflight_head(root, version)

    archive = root / "build" / "SilverScreen.xcarchive"
    export_dir = root / "build" / "export"
    if archive.exists():
        shutil.rmtree(archive)
    if export_dir.exists():
        shutil.rmtree(export_dir)

    if upload:
        # Fail before the archive, not minutes later at upload.
        problem = key_path_problem(
            os.environ.get("ASC_KEY_ID", "").strip(), os.environ.get("ASC_KEY_PATH", "").strip()
        )
        if problem:
            raise ReleaseError(problem)

    auth = _xcode_auth_args()
    _run_visible(
        [
            "xcodebuild",
            "archive",
            "-project",
            "SilverScreen.xcodeproj",
            "-scheme",
            "SilverScreen",
            "-configuration",
            "Release",
            "-destination",
            "generic/platform=iOS",
            "-archivePath",
            str(archive),
            "-allowProvisioningUpdates",
            *auth,
        ],
        root,
    )
    _verify_archive(archive, version)
    _run_visible(
        [
            "xcodebuild",
            "-exportArchive",
            "-archivePath",
            str(archive),
            "-exportPath",
            str(export_dir),
            "-exportOptionsPlist",
            "distribution/ExportOptions.plist",
            "-allowProvisioningUpdates",
            *auth,
        ],
        root,
    )

    ipa = export_dir / "SilverScreen.ipa"
    if not ipa.is_file():
        found = list(export_dir.glob("*.ipa"))
        if len(found) != 1:
            raise ReleaseError(f"Export did not produce an IPA in {export_dir}.")
        ipa = found[0]

    if upload:
        command, env = _upload_command(ipa)
        _run_visible(command, root, env)
        return f"Uploaded {ipa.name} for {version.label()}. It will show up in TestFlight after processing.\n"

    return (
        f"Exported {ipa} for {version.label()}.\n"
        "Upload with: python3 scripts/release.py archive --upload\n"
    )


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)

    sub.add_parser("status", help="Show the version, branch, and release tags.")
    sub.add_parser(
        "notes",
        help="Show the notes the next cut will record from merged PRs since the last TestFlight tag.",
    )
    sub.add_parser("check", help="Fail if version files and the Xcode project disagree.")

    bump = sub.add_parser("bump", help="Advance the marketing version. Does not commit.")
    bump.add_argument("kind", choices=("patch", "minor", "major"))

    cut = sub.add_parser("cut", help="Commit the next build and tag it for TestFlight.")
    cut.add_argument(
        "--branch",
        default="main",
        help="Branch this cut must be on. Pass the hotfix branch name when not cutting from main.",
    )

    promote = sub.add_parser("promote", help="Tag this TestFlight commit for the App Store.")
    promote.add_argument(
        "--retarget",
        action="store_true",
        help="Move the local v tag onto a newer TestFlight build of the same marketing version.",
    )
    promote.add_argument(
        "--build",
        type=int,
        help="Tag this build's TestFlight commit without checking it out (from main, say).",
    )
    promote.add_argument(
        "--no-media",
        action="store_true",
        help="Skip uploading marketing/output to App Store Connect after tagging.",
    )

    archive = sub.add_parser("archive", help="Archive the current TestFlight tag.")
    archive.add_argument("--upload", action="store_true", help="Upload the IPA to App Store Connect.")

    tf_notes = sub.add_parser(
        "tf-notes",
        help="Push CHANGELOG notes for the current build to TestFlight What to Test.",
    )
    tf_notes.add_argument(
        "--locale",
        default="en-US",
        help="Beta localization locale (default en-US).",
    )
    tf_notes.add_argument(
        "--wait",
        type=int,
        default=0,
        metavar="SECONDS",
        help="Poll this long for the uploaded build to appear in App Store Connect.",
    )

    media = sub.add_parser(
        "media",
        help="Sync marketing/output screenshots, app preview, and header and search art to App Store Connect.",
    )
    media.add_argument("--apply", action="store_true", help="Upload. Without it, print the plan only.")
    media.add_argument(
        "--appearance",
        choices=("light", "dark"),
        default="dark",
        help="Which set to upload. App Store Connect takes one appearance per slot (default dark).",
    )
    media.add_argument(
        "--duo",
        choices=("outer", "inner"),
        default="outer",
        help="Which iPhone Duo screen's set to place (default outer, the one Apple's API is known to accept).",
    )
    media.add_argument("--locale", default="en-US", help="Version localization (default en-US).")
    media.add_argument(
        "--live",
        action="store_true",
        help="Place approved header and search art on the live version, where it shows at once.",
    )

    rollout = sub.add_parser(
        "rollout",
        help="Start or halt App Store phased release for the current marketing version.",
    )
    rollout_group = rollout.add_mutually_exclusive_group(required=True)
    rollout_group.add_argument(
        "--start",
        action="store_true",
        help="Resume a paused phased release (ACTIVE).",
    )
    rollout_group.add_argument(
        "--halt",
        action="store_true",
        help="Pause phased release (PAUSED).",
    )
    rollout_group.add_argument(
        "--complete",
        action="store_true",
        help="Release to everyone now (COMPLETE).",
    )

    submit = sub.add_parser(
        "submit",
        help="Preflight, tag, upload media and store copy, attach the build, set the rollout, and submit for review.",
    )
    submit.add_argument("--build", type=int, required=True, help="TestFlight build number to submit.")
    submit.add_argument(
        "--rollout",
        choices=ROLLOUTS,
        required=True,
        help="phased (7 days from approval), immediate (everyone on approval), or manual (you release it). No default.",
    )
    submit.add_argument("--dry-run", action="store_true", help="Run the checks and print the plan only.")
    submit.add_argument(
        "--accept-media",
        action="store_true",
        help="Skip the check that marketing/output was rendered from this build.",
    )
    return parser


def wait_for(lookup, timeout: float, interval: float = 30, sleep=time.sleep, clock=time.monotonic):
    """Call lookup until it returns a value or timeout seconds pass. Returns None on timeout."""
    deadline = clock() + timeout
    while True:
        found = lookup()
        if found is not None or clock() >= deadline:
            return found
        sleep(interval)


def cmd_tf_notes(root: Path, locale: str, wait: float = 0) -> str:
    """Upload changelog bullets for this build to TestFlight.

    An upload returns before App Store Connect registers the build, so CI
    passes --wait to poll for it instead of failing straight away.
    """
    from asc_api import ASCClient, ASCError, load_credentials

    require_valid(root)
    _, version = load_version(root)
    notes = notes_for_version((root / "CHANGELOG.md").read_text(encoding="utf-8"), version)
    try:
        client = ASCClient(load_credentials())
        app_id = client.app_id()
        if wait > 0:
            print(f"Waiting up to {int(wait)}s for App Store Connect to register {version.label()}.", flush=True)
        build_id = wait_for(
            lambda: client.find_build_id(app_id, version.marketing, str(version.build)),
            timeout=wait,
        )
        if build_id is None:
            raise ReleaseError(
                f"App Store Connect has not registered {version.label()} yet. "
                "Retry tf-notes once it shows in TestFlight."
            )
        client.set_testflight_notes(build_id, notes, locale=locale)
    except ASCError as error:
        raise ReleaseError(str(error)) from error
    return f"Updated TestFlight What to Test for {version.label()} ({locale}).\n"


def cmd_rollout(root: Path, start: bool, complete: bool = False) -> str:
    """Resume, pause, or finish App Store phased release for the marketing version on HEAD.

    The phased release itself is set up by `submit --rollout phased`, before review,
    because Apple can't add one to a version that is already live.
    """
    from asc_api import ASCClient, ASCError, load_credentials

    require_valid(root)
    _, version = load_version(root)
    state = "COMPLETE" if complete else "ACTIVE" if start else "PAUSED"
    try:
        client = ASCClient(load_credentials())
        app_id = client.app_id()
        version_id = client.app_store_version_id(app_id, version.marketing)
        client.set_phased_release(version_id, state)
    except ASCError as error:
        raise ReleaseError(str(error)) from error
    verb = {"COMPLETE": "Released to everyone", "ACTIVE": "Resumed", "PAUSED": "Paused"}[state]
    return f"{verb}: phased release for {version.marketing} ({state}).\n"


def cmd_media(
    root: Path,
    apply: bool,
    appearance: str = "dark",
    duo: str = "outer",
    locale: str = "en-US",
    live: bool = False,
    client=None,
    log=print,
    marketing: str | None = None,
) -> str:
    """Sync marketing/output/ to the App Store version for `marketing` (default: Version.xcconfig's).

    Without apply it reads App Store Connect and prints the plan. See asc_media.py.
    """
    from asc_api import ASCClient, ASCError, load_credentials
    from asc_media import MediaError, MediaSync, collect_slots

    require_valid(root)
    if marketing is None:
        marketing = load_version(root)[1].marketing
    output = root / "marketing" / "output"
    if not (output / "appstore").is_dir():
        raise ReleaseError(
            f"No {output / 'appstore'}. Run python3 scripts/marketing.py refresh on the Mac first."
        )
    try:
        config = json.loads((root / "marketing" / "titles.json").read_text(encoding="utf-8"))
        # The simulator records unevenly, so the App Store gets no app preview
        # until there is a smooth one; see "App preview" in marketing/README.md.
        slots, notes = collect_slots(output, appearance, duo, app_preview=config.get("appPreview", True))
        for note in notes:
            log(note)
        sync = MediaSync(client or ASCClient(load_credentials()), apply=apply, log=log)
        app_id = sync.client.app_id()
        sync.run(app_id, marketing, slots, locale=locale, live=live)
    except (ASCError, MediaError) as error:
        raise ReleaseError(str(error)) from error
    if sync.failures:
        raise ReleaseError("Some media did not sync:\n  " + "\n  ".join(sync.failures))
    if not sync.changes:
        return "App Store media already matches marketing/output.\n"
    if not apply:
        return f"{sync.changes} change(s) planned. Run again with --apply to upload.\n"
    return f"Synced {sync.changes} change(s) to App Store Connect.\n"


def media_after_promote(root: Path, run=cmd_media, log=print, marketing: str | None = None) -> str:
    """The media step `promote` runs once the v tag exists, before you submit for review.

    TestFlight cuts do not touch the store listing; only an App Store push does.
    App Store Connect locks a version's screenshots once it is in review, so a
    failed sync stops promote with an error instead of a note that is easy to
    miss. The v tag is local until you push it, and rerunning promote on the same
    commit only reruns this step, so stopping costs nothing.
    """
    if not (root / "marketing" / "output" / "appstore").is_dir():
        return (
            "Skipped App Store media: no marketing/output/appstore here. "
            "Run python3 scripts/marketing.py refresh, then python3 scripts/release.py media --apply "
            "before you submit.\n"
        )
    try:
        return run(root, apply=True, log=log, marketing=marketing)
    except Exception as error:  # noqa: BLE001 — any failure, including an unexpected API shape, must stop the submit.
        raise ReleaseError(
            f"App Store media did not finish: {error}\n"
            "Tagging is done. Fix that, then rerun promote before you submit for review."
        ) from error


# MARK: - Submit

# How the approved version reaches people. Claude asks which one every time.
ROLLOUTS = ("phased", "immediate", "manual")
ROLLOUT_LABELS = {
    "phased": "7-day phased release, starting as soon as Apple approves",
    "immediate": "everyone at once, as soon as Apple approves",
    "manual": "held after approval until you release it in App Store Connect",
}


def media_problems(root: Path, commit: str, accept_media: bool = False) -> list[str]:
    """Whether marketing/output was drawn from this build's app code and today's titles.json.

    marketing/output is gitignored and per-checkout, so an old render would otherwise
    upload silently. `marketing.py refresh` writes the stamp; partial renders clear it.
    """
    if accept_media:
        return []
    import marketing

    output = root / "marketing" / "output"
    if not (output / "appstore").is_dir():
        return ["No marketing/output/appstore here. Run python3 scripts/marketing.py refresh."]
    stamp_path = output / marketing.STAMP
    if not stamp_path.is_file():
        return [
            "marketing/output has no render stamp (an older render, or a partial one since the last refresh). "
            "Run python3 scripts/marketing.py refresh, or pass --accept-media after checking it by eye."
        ]
    stamp = json.loads(stamp_path.read_text(encoding="utf-8"))
    problems = []
    build_tree = git(root, "rev-parse", f"{commit}:SilverScreen").stdout.strip()
    if stamp.get("appTree") != build_tree or stamp.get("appDirty"):
        problems.append(
            f"Screenshots were drawn from {str(stamp.get('commit'))[:7]}, whose app code differs from this build. "
            "Check out the build's tag and run marketing.py refresh, or pass --accept-media."
        )
    if "unconfirmed" not in stamp:
        problems.append(
            "The render predates the loaded-image check, so its screenshots may show placeholders. "
            "Run marketing.py refresh again."
        )
    else:
        # The inner Duo screen isn't uploaded (media syncs the outer one).
        unconfirmed = [shot for shot in stamp["unconfirmed"] if not shot.startswith("duo/")]
        if unconfirmed:
            problems.append(
                "These screenshots weren't confirmed to have every image loaded: "
                + ", ".join(unconfirmed)
                + ". Run marketing.py screenshots for them, then refresh."
            )
    config = json.loads((root / "marketing" / "titles.json").read_text(encoding="utf-8"))
    if stamp.get("config") != marketing.media_config_digest(config):
        problems.append("titles.json changed since the last refresh. Run marketing.py refresh again.")
    return problems


def store_copy(root: Path) -> dict[str, str]:
    """The store text from titles.json, rendered and checked like marketing.py metadata."""
    import marketing

    config = json.loads((root / "marketing" / "titles.json").read_text(encoding="utf-8"))
    return marketing.render_metadata(config)


def whats_new_problems(root: Path, marketing_version: str, whats_new: str) -> list[str]:
    """What's New must be rewritten for each marketing version."""
    for tag in recent_tags(root, "v*"):
        if tag == f"v{marketing_version}":
            continue
        shown = git(root, "show", f"{tag}:marketing/titles.json", check=False)
        if shown.returncode != 0:
            return []
        previous = (json.loads(shown.stdout).get("metadata") or {}).get("whatsNew", "")
        if previous and previous.strip() == whats_new.strip():
            return [f"metadata.whatsNew in titles.json is the same as {tag}'s. Write it for {marketing_version}."]
        return []
    return []


def review_notes(root: Path) -> str:
    """Optional App Review notes for this version, from titles.json `metadata.reviewNotes`."""
    config = json.loads((root / "marketing" / "titles.json").read_text(encoding="utf-8"))
    return str((config.get("metadata") or {}).get("reviewNotes") or "").strip()


def cmd_submit(
    root: Path,
    build: int,
    rollout: str,
    dry_run: bool = False,
    accept_media: bool = False,
    client=None,
    log=print,
    media=cmd_media,
) -> str:
    """Ship a TestFlight build to App Review in one step.

    Checks everything first (the build has processed, marketing/output matches it, the
    store copy passes, What's New is new), then tags it, uploads the media, writes the
    store copy, attaches the build, sets the rollout, and submits. `rollout` has no
    default on purpose: phased, immediate, or manual is decided each release.
    """
    from asc_api import ASCClient, ASCError, load_credentials

    if rollout not in ROLLOUTS:
        raise ReleaseError(f"--rollout must be one of {', '.join(ROLLOUTS)}.")
    require_valid(root)
    version, commit = build_tag(root, build)

    problems = media_problems(root, commit, accept_media)
    fields = store_copy(root)
    import marketing

    problems += [f"Store copy: {problem}" for problem in marketing.metadata_problems(fields)]
    problems += whats_new_problems(root, version.marketing, fields["whatsNew"])
    existing_tag = tag_commit(root, version.appstore_tag)
    if existing_tag is not None and existing_tag != commit:
        problems.append(
            f"{version.appstore_tag} already points at another build. Run promote --retarget --build {build} first."
        )

    try:
        client = client or ASCClient(load_credentials())
        app_id = client.app_id()
        build_id = client.find_build_id(app_id, version.marketing, str(build))
        if build_id is None:
            problems.append(f"App Store Connect has no build {version.label()}.")
        else:
            state = client.build_processing_state(build_id)
            if state != "VALID":
                problems.append(f"Build {version.label()} is {state or 'not processed'} in App Store Connect, not VALID.")
    except ASCError as error:
        raise ReleaseError(str(error)) from error

    if problems:
        raise ReleaseError("Not ready to submit:\n  - " + "\n  - ".join(problems))

    plan = (
        f"Submit {version.label()} ({version.appstore_tag}) for review.\n"
        f"Rollout: {ROLLOUT_LABELS[rollout]}.\n"
    )
    if dry_run:
        return "Preflight passed.\n" + plan + "Run again without --dry-run to submit.\n"

    log(plan.rstrip())
    log(cmd_promote(root, retarget=False, build=build).rstrip())
    log(media(root, apply=True, log=log, marketing=version.marketing).rstrip())
    try:
        version_id = client.app_store_version_id(app_id, version.marketing)
        localization = client.version_localization_id(version_id)
        client.set_version_localization(
            localization,
            {
                "description": fields["description"],
                "keywords": fields["keywords"],
                "promotionalText": fields["promotionalText"],
                "whatsNew": fields["whatsNew"],
            },
        )
        client.set_app_info_localization(
            client.editable_app_info_id(app_id),
            {"name": fields["name"], "subtitle": fields["subtitle"]},
        )
        log("Wrote the store copy from titles.json.")
        client.attach_build(version_id, build_id)
        log(f"Attached build {build}.")
        client.set_release_type(version_id, "MANUAL" if rollout == "manual" else "AFTER_APPROVAL")
        client.plan_phased_release(version_id, phased=rollout == "phased")
        log(f"Rollout set: {ROLLOUT_LABELS[rollout]}.")
        notes = review_notes(root)
        if notes and not client.set_review_notes(version_id, notes):
            log("No App Review details on this version yet; add contact info and notes in App Store Connect.")
        client.submit_for_review(app_id, version_id)
    except ASCError as error:
        raise ReleaseError(
            f"{error}\nThe tag and media are in place; fix that and run submit again."
        ) from error
    return (
        f"Submitted {version.label()} for App Review ({ROLLOUT_LABELS[rollout]}).\n"
        f"Push the tag: git push origin {version.appstore_tag}\n"
    )


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    root = Path.cwd()
    # Allow `import asc_api` when invoked as `python3 scripts/release.py`.
    scripts_dir = Path(__file__).resolve().parent
    if str(scripts_dir) not in sys.path:
        sys.path.insert(0, str(scripts_dir))
    try:
        if args.command == "check":
            require_valid(root)
            print("Release files agree.")
        elif args.command == "status":
            require_valid(root)
            print(render_status(root), end="")
        elif args.command == "notes":
            require_valid(root)
            print(render_notes(root), end="")
        elif args.command == "bump":
            print(cmd_bump(root, args.kind), end="")
        elif args.command == "cut":
            from datetime import date

            print(cmd_cut(root, args.branch, date.today().isoformat()), end="")
        elif args.command == "promote":
            print(cmd_promote(root, args.retarget, build=args.build), end="", flush=True)
            if not args.no_media:
                marketing = build_tag(root, args.build)[0].marketing if args.build else None
                print(media_after_promote(root, marketing=marketing), end="")
        elif args.command == "archive":
            print(cmd_archive(root, args.upload), end="")
        elif args.command == "tf-notes":
            print(cmd_tf_notes(root, args.locale, args.wait), end="")
        elif args.command == "media":
            print(
                cmd_media(
                    root,
                    apply=args.apply,
                    appearance=args.appearance,
                    duo=args.duo,
                    locale=args.locale,
                    live=args.live,
                ),
                end="",
            )
        elif args.command == "rollout":
            print(cmd_rollout(root, start=args.start, complete=args.complete), end="")
        elif args.command == "submit":
            print(
                cmd_submit(
                    root,
                    args.build,
                    args.rollout,
                    dry_run=args.dry_run,
                    accept_media=args.accept_media,
                ),
                end="",
            )
        else:
            parser.error(f"unknown command {args.command}")
    except ReleaseError as error:
        print(f"error: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
