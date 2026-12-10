#!/usr/bin/env python3
"""App Store screenshots and website videos for Silver Screen.

Everything reads marketing/titles.json: the shots to take, the website tour, and
the library a capture launch starts with. See marketing/README.md.

  suggest      Shortlist current TMDB hits worth featuring (you pick; nothing is written).
  hydrate      Fill title, poster, dates, genres, and scores in titles.json from TMDB ids.
  screenshots  Run the MarketingCapture UI test per device and appearance; save raw PNGs.
  frame        Put each raw PNG on a captioned background at App Store size.
  header       Product page header (21:9) and search results art (3:2) from raw PNGs;
               --motion also renders the looping header video.
  metadata     Store copy (subtitle, promotional text, description, keywords), checked
               against Apple's limits and rules. `frame` runs it too.
  refresh      Everything for a new App Store version: screenshots, frame, header,
               metadata (and the tour with --videos).
  videos       Record the website tour and encode MP4, WebM, and a poster frame.

No third-party packages. Tests import this module and never hit the network.
"""

from __future__ import annotations

import argparse
import datetime as dt
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import threading
import time
import urllib.parse
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TITLES = os.path.join(ROOT, "marketing", "titles.json")
OUTPUT = os.path.join(ROOT, "marketing", "output")
# Simulator apps cannot read or write ~/Documents (macOS privacy protection), where
# a checkout often lives. The app and test runner get a copy here instead.
STAGE = "/tmp/ss-marketing"
TMDB_API = "https://api.themoviedb.org/3"

# TMDB genres that rarely make a good screenshot: kids, news, reality, soap, talk.
SKIP_TV_GENRES = {10762, 10763, 10764, 10766, 10767}
MIN_VOTES = {"movie": 200, "tv": 100}

# App Store screenshot sets. Apple requires a 6.3" iPhone set ("Dynamic Island,
# medium"), a large iPhone set (6.9" here), and a 13" iPad set when the app runs on
# iPad. The 6.3" set is framed from the 6.9" captures: same shape, so no extra run.
# iPhone Duo has two sets, one per screen, from one simulator: `display` names the
# screen to capture (`simctl io <udid> enumerate`). simctl cannot fold a Duo, so a
# pass whose screen is off waits for someone to fold or unfold it in Device Hub.
# Unfolded, the inner screen opens like a book, so its set is landscape; App Store
# Connect takes either orientation for both screens.
DEVICES = {
    "iphone": {
        "name": "SS Marketing iPhone 17 Pro Max",
        "type": "com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro-Max",
        "size": (1320, 2868),
    },
    "iphone-6.3": {
        "raw_from": "iphone",
        "size": (1206, 2622),
    },
    "ipad": {
        "name": "SS Marketing iPad Pro 13",
        "type": "com.apple.CoreSimulator.SimDeviceType.iPad-Pro-13-inch-M5-12GB",
        "size": (2064, 2752),
    },
    "duo": {
        "name": "SS Marketing iPhone Duo",
        "type": "com.apple.CoreSimulator.SimDeviceType.iPhone-Duo",
        "size": (2853, 2007),
        "display": "primary-1",
    },
    "duo-outer": {
        "simulator": "duo",
        "size": (1398, 2034),
        "display": "primary",
        "folded": True,
    },
}
CAPTURE_DEVICES = [name for name, spec in DEVICES.items() if "raw_from" not in spec]
# The tour records the default display, which on the Duo is the outer screen.
VIDEO_DEVICES = [name for name in CAPTURE_DEVICES if "display" not in DEVICES[name]]
APPEARANCES = ("light", "dark")
APP_NAME = "Silver Screen"
# Apple's creative asset sizes (iOS 27): product page header and search results.
BANNERS = {"header": (3840, 1646), "search": (3840, 2560)}
# In-App Event media: the card (search results, product page, Today) and the
# event details page. Apple's sizes; one appearance, since the store shows events
# the same in light and dark.
EVENT_MEDIA = {"card": (1920, 1080), "details": (1080, 1920)}
# Header video: Apple takes 30 or 60 fps and 5 to 30 seconds, muted and looping.
# `loops` is how many times the film strip's pattern runs past in that time; a
# whole number keeps the loop seamless.
HEADER_MOTION = {"seconds": 12, "fps": 30, "loops": 2}


# MARK: - TMDB


def _xcconfig_value(name: str, xcconfig_text: str) -> str:
    """One `NAME = value` line from Secrets.xcconfig, with xcconfig's `$()` escape removed."""
    match = re.search(rf"^\s*{name}\s*=\s*(\S+)\s*$", xcconfig_text, re.M)
    return match.group(1).replace("$()", "") if match else ""


def read_connection(environ: dict | None = None, xcconfig_text: str | None = None) -> tuple[str, str | None]:
    """Where to send TMDB calls: `(base URL, token)`.

    A read token ($TMDB_ACCESS_TOKEN, else Secrets.xcconfig) calls TMDB directly. Without one,
    a `TMDB_BASE_URL` that points at the worker/ proxy is used with no token, because the
    proxy adds it. Exits when neither is set."""
    environ = os.environ if environ is None else environ
    if xcconfig_text is None:
        path = os.path.join(ROOT, "Secrets.xcconfig")
        xcconfig_text = open(path, encoding="utf-8").read() if os.path.exists(path) else ""
    token = environ.get("TMDB_ACCESS_TOKEN", "").strip() or _xcconfig_value("TMDB_ACCESS_TOKEN", xcconfig_text)
    if token:
        return TMDB_API, token
    base = (environ.get("TMDB_BASE_URL", "").replace("$()", "").strip()
            or _xcconfig_value("TMDB_BASE_URL", xcconfig_text)).rstrip("/")
    if base.startswith("https://") and urllib.parse.urlparse(base).hostname != urllib.parse.urlparse(TMDB_API).hostname:
        return base, None
    sys.exit("No TMDB token or proxy: set TMDB_ACCESS_TOKEN, or TMDB_BASE_URL to the worker/ proxy, "
             "in the environment or Secrets.xcconfig.")


def make_tmdb(token: str | None, opener=None, base: str = TMDB_API):
    """Returns get(path, **params) -> dict. The token rides in the header, never the URL.
    With no token (the proxy), no Authorization header is sent."""
    opener = opener or urllib.request.urlopen
    # Cloudflare (in front of the worker/ proxy) rejects urllib's default User-Agent with error 1010.
    headers = {"Accept": "application/json", "User-Agent": "SilverScreen-marketing/1.0"}
    if token:
        headers["Authorization"] = f"Bearer {token}"

    def get(path: str, **params) -> dict:
        query = urllib.parse.urlencode({"language": "en-US", **params})
        request = urllib.request.Request(f"{base}{path}?{query}", headers=headers)
        with opener(request, timeout=30) as response:
            return json.load(response)

    return get


# MARK: - suggest


def candidate(raw: dict, kind: str, source: str, today: str) -> dict | None:
    """One trending or popular row, or None when it would not read well in a screenshot."""
    date = raw.get("release_date") if kind == "movie" else raw.get("first_air_date")
    if not date or date > today:
        return None
    if raw.get("adult"):
        return None
    if raw.get("vote_count", 0) < MIN_VOTES[kind]:
        return None
    if kind == "tv" and SKIP_TV_GENRES & set(raw.get("genre_ids", [])):
        return None
    if not raw.get("poster_path") or not raw.get("backdrop_path"):
        return None
    return {
        "id": raw["id"],
        "kind": kind,
        "title": raw.get("title" if kind == "movie" else "name") or "",
        "year": date[:4],
        "language": raw.get("original_language", ""),
        "voteAverage": round(raw.get("vote_average", 0), 1),
        "votes": raw.get("vote_count", 0),
        "sources": [source],
    }


def merge_candidates(rows: list[dict]) -> list[dict]:
    """Collapses repeats; a title on both trending and popular ranks above one on either."""
    merged: dict[tuple, dict] = {}
    order: list[tuple] = []
    for row in rows:
        key = (row["kind"], row["id"])
        if key in merged:
            merged[key]["sources"] = sorted(set(merged[key]["sources"]) | set(row["sources"]))
        else:
            merged[key] = dict(row)
            order.append(key)
    ranked = sorted(order, key=lambda key: (-len(merged[key]["sources"]), order.index(key)))
    return [merged[key] for key in ranked]


def suggest(get, today: str, english_only: bool, limit: int, trending: bool = True) -> list[dict]:
    """Release-ready trending and popular titles, movies then TV, `limit` of each.
    `trending=False` drops the /trending feeds, which the worker/ proxy does not allow."""
    rows = []
    feeds = (
        ("movie", "trending", "/trending/movie/week", {}),
        ("movie", "now playing", "/movie/now_playing", {"region": "US"}),
        ("movie", "popular", "/movie/popular", {"region": "US"}),
        ("tv", "trending", "/trending/tv/week", {}),
        ("tv", "popular", "/tv/popular", {}),
    )
    for kind, source, path, params in feeds:
        if not trending and path.startswith("/trending/"):
            continue
        for page in (1, 2):
            for raw in get(path, page=page, **params).get("results", []):
                row = candidate(raw, kind, source, today)
                if row and (not english_only or row["language"] == "en"):
                    rows.append(row)
    merged = merge_candidates(rows)
    movies = [row for row in merged if row["kind"] == "movie"][:limit]
    shows = [row for row in merged if row["kind"] == "tv"][:limit]
    return movies + shows


def print_suggestions(rows: list[dict], featured: set[tuple]) -> None:
    for kind, heading in (("movie", "Movies"), ("tv", "TV")):
        print(f"\n{heading}")
        print(f"  {'id':>8}  {'year':4}  {'score':>5}  {'votes':>6}  title  [feeds]")
        for row in (r for r in rows if r["kind"] == kind):
            mark = "*" if (row["kind"], row["id"]) in featured else " "
            print(
                f"{mark} {row['id']:>8}  {row['year']:4}  {row['voteAverage']:>5}  {row['votes']:>6}  "
                f"{row['title']}  [{', '.join(row['sources'])}]"
            )
    print("\n* already in marketing/titles.json")


# MARK: - hydrate


def item_from_details(details: dict, kind: str, keep: dict) -> dict:
    """A library item rebuilt from TMDB details. Score and note are the user's and survive."""
    date = details.get("release_date") if kind == "movie" else details.get("first_air_date")
    item = {
        "id": details["id"],
        "kind": kind,
        "title": details.get("title" if kind == "movie" else "name") or keep.get("title", ""),
        "posterPath": details.get("poster_path"),
        "releaseDate": date or None,
        "genres": [genre["name"] for genre in details.get("genres", [])],
        "voteAverage": round(details.get("vote_average", 0), 3),
        "popularity": round(details.get("popularity", 0), 3),
    }
    for field in ("score", "note"):
        if keep.get(field) is not None:
            item[field] = keep[field]
    return item


def library_items(library: dict):
    """Every item in the seed, in file order, as mutable dicts."""
    yield from library.get("watched", [])
    yield from library.get("watchlist", [])
    for custom in library.get("lists", []):
        yield from custom.get("items", [])


def hydrate(config: dict, get) -> int:
    """Rewrites each movie or series item in place. Returns how many were refreshed."""
    count = 0
    for item in library_items(config.get("library", {})):
        if item.get("kind") not in ("movie", "tv"):
            continue
        details = get(f"/{item['kind']}/{item['id']}")
        refreshed = item_from_details(details, item["kind"], item)
        item.clear()
        item.update(refreshed)
        count += 1
    config["refreshed"] = dt.date.today().isoformat()
    return count


# MARK: - simulators


def run(command: list[str], log_path: str | None = None, env: dict | None = None) -> None:
    """Runs a command with live output; with a log path, output also goes to that file."""
    print("$", " ".join(command), flush=True)
    if log_path is None:
        subprocess.run(command, check=True, env=env)
        return
    os.makedirs(os.path.dirname(log_path), exist_ok=True)
    with open(log_path, "w", encoding="utf-8") as log:
        process = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, env=env)
        for line in process.stdout:
            log.write(line)
            log.flush()
            if re.search(r"error:|Test Case .* (passed|failed)|\*\* .* \*\*|Skipped", line):
                print("  ", line.rstrip(), flush=True)
        if process.wait() != 0:
            sys.exit(f"Failed: {' '.join(command[:3])}… (log: {os.path.relpath(log_path, ROOT)})")


def simulator_spec(device: str) -> dict:
    """The simulator a set is captured on; the Duo's outer set shares the inner set's."""
    return DEVICES[DEVICES[device].get("simulator", device)]


def simulator_udid(device: str) -> str:
    """The marketing simulator for an idiom, created and booted on first use."""
    spec = simulator_spec(device)
    listing = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "devices", "available", "-j"]))
    for runtime_devices in listing["devices"].values():
        for entry in runtime_devices:
            if entry["name"] == spec["name"]:
                udid = entry["udid"]
                break
        else:
            continue
        break
    else:
        udid = subprocess.check_output(["xcrun", "simctl", "create", spec["name"], spec["type"]], text=True).strip()
    subprocess.run(["xcrun", "simctl", "boot", udid], capture_output=True)
    subprocess.run(["xcrun", "simctl", "bootstatus", udid, "-b"], check=True, capture_output=True)
    return udid


def shutdown_simulator(udid: str) -> None:
    """Frees the simulator's memory. On a 16 GB Mac, two booted marketing simulators
    plus Xcode push launches into paging stalls that look like hangs."""
    simctl("shutdown", udid, check=False, attempts=1, timeout=120)


def prepare_simulator(udid: str, appearance: str) -> None:
    """Apple's marketing status bar (9:41, full signal and battery) and the requested theme."""
    subprocess.run(
        [
            "xcrun", "simctl", "status_bar", udid, "override",
            "--time", "9:41", "--dataNetwork", "wifi", "--wifiMode", "active", "--wifiBars", "3",
            "--cellularMode", "active", "--cellularBars", "4", "--batteryState", "charged", "--batteryLevel", "100",
        ],
        check=True,
    )
    subprocess.run(["xcrun", "simctl", "ui", udid, "appearance", appearance], check=True)


def destination(udid: str) -> str:
    return f"platform=iOS Simulator,id={udid}"


def build_for_testing(udid: str) -> None:
    run(
        ["xcodebuild", "build-for-testing", "-scheme", "SilverScreenMarketing", "-destination", destination(udid),
         f"INFOPLIST_KEY_CFBundleDisplayName={APP_NAME}"],
        os.path.join(OUTPUT, "logs", "build.log"),
    )


def ui_test(udid: str, test: str, out_dir: str, log_name: str, clear_stage: bool = True) -> None:
    """Runs one MarketingCaptureTests method. TEST_RUNNER_ variables reach the test process."""
    os.makedirs(STAGE, exist_ok=True)
    staged_titles = os.path.join(STAGE, "titles.json")
    shutil.copyfile(TITLES, staged_titles)
    staged_out = os.path.join(STAGE, "out")
    if clear_stage:
        shutil.rmtree(staged_out, ignore_errors=True)
    env = dict(os.environ)
    env["TEST_RUNNER_SS_MARKETING_TITLES"] = staged_titles
    env["TEST_RUNNER_SS_MARKETING_OUT"] = staged_out
    try:
        run(
            [
                "xcodebuild", "test-without-building", "-scheme", "SilverScreenMarketing",
                "-destination", destination(udid),
                f"-only-testing:SilverScreenUITests/MarketingCaptureTests/{test}",
            ],
            os.path.join(OUTPUT, "logs", log_name),
            env=env,
        )
    finally:
        os.makedirs(out_dir, exist_ok=True)
        for name in os.listdir(staged_out) if os.path.isdir(staged_out) else []:
            if name.endswith((".png", ".json")):
                shutil.copyfile(os.path.join(staged_out, name), os.path.join(out_dir, name))


# MARK: - screenshots and frames


def raw_dir(device: str, appearance: str) -> str:
    return os.path.join(OUTPUT, "raw", device, appearance)


def install_app(udid: str) -> str:
    """Builds the Debug app for this simulator, installs it, and returns its bundle id."""
    run(
        # iPadOS shows the app's name in the status bar; use the App Store name, not "Silver Dev".
        ["xcodebuild", "build", "-scheme", "SilverScreen", "-destination", destination(udid),
         f"INFOPLIST_KEY_CFBundleDisplayName={APP_NAME}"],
        os.path.join(OUTPUT, "logs", "build-app.log"),
    )
    settings = subprocess.check_output(
        ["xcodebuild", "-showBuildSettings", "-scheme", "SilverScreen", "-destination", destination(udid)],
        text=True, stderr=subprocess.DEVNULL,
    )
    products = re.search(r"^\s*BUILT_PRODUCTS_DIR = (.+)$", settings, re.M).group(1)
    bundle_id = re.search(r"^\s*PRODUCT_BUNDLE_IDENTIFIER = (.+)$", settings, re.M).group(1)
    subprocess.run(["xcrun", "simctl", "install", udid, os.path.join(products, "SilverScreen.app")], check=True)
    return bundle_id


def simctl(*args: str, env: dict | None = None, check: bool = True, attempts: int = 3, timeout: int = 90) -> None:
    """One simctl call with a timeout. A busy CoreSimulator sometimes never answers a
    launch or terminate; a retry usually goes through where waiting does not."""
    for attempt in range(1, attempts + 1):
        try:
            result = subprocess.run(["xcrun", "simctl", *args], capture_output=True, text=True, env=env, timeout=timeout)
        except subprocess.TimeoutExpired:
            print(f"  simctl {args[0]} timed out (attempt {attempt}/{attempts})", flush=True)
            continue
        if result.returncode == 0 or not check:
            return
        print(f"  simctl {args[0]} failed: {result.stderr.strip()[:200]}", flush=True)
    if check:
        sys.exit(f"simctl {args[0]} did not succeed after {attempts} attempts.")


def demo_environment(step: dict) -> dict:
    """simctl passes SIMCTL_CHILD_ variables to the launched app without the prefix."""
    env = dict(os.environ)
    env["SIMCTL_CHILD_SS_DEMO_MODE"] = "1"
    env["SIMCTL_CHILD_SS_DEMO_SEED"] = os.path.join(STAGE, "titles.json")
    env["SIMCTL_CHILD_SS_DEMO_ROUTE"] = json.dumps(step.get("route") or {}, separators=(",", ":"))
    env["SIMCTL_CHILD_SS_DEMO_OPEN_LIST"] = step.get("openList", "")
    env["SIMCTL_CHILD_SS_DEMO_GUIDE_SCOPE"] = step.get("guideScope", "")
    return env


def lit_share(bmp: bytes, step: int = 97) -> float:
    """Share of sampled pixels that are not near-black, from an uncompressed 24- or
    32-bit BMP. A screen that is off (black, or a boot spinner) reads under 0.1%; even a
    dark, empty home screen reads near 1%."""
    offset = int.from_bytes(bmp[10:14], "little")
    width = int.from_bytes(bmp[18:22], "little", signed=True)
    height = abs(int.from_bytes(bmp[22:26], "little", signed=True))
    depth = int.from_bytes(bmp[28:30], "little") // 8
    # Rows are padded to 4 bytes, so sample by pixel index, not by byte stride.
    row = (width * depth + 3) // 4 * 4
    samples = range(0, width * height, step)
    lit = 0
    for index in samples:
        start = offset + (index // width) * row + (index % width) * depth
        if max(bmp[start:start + 3]) > 40:
            lit += 1
    return lit / max(len(samples), 1)


def screen_is_on(udid: str, device: str, wait: float = 30) -> bool:
    """Whether the Duo screen this set captures is the live one: a folded Duo leaves
    the inner screen black, an unfolded one the outer. Both stay black for a few
    seconds after `bootstatus` returns, so this waits up to `wait` seconds for light."""
    os.makedirs(STAGE, exist_ok=True)
    png, bmp = os.path.join(STAGE, "probe.png"), os.path.join(STAGE, "probe.bmp")
    deadline = time.monotonic() + wait
    while True:
        if os.path.exists(png):
            os.remove(png)
        # A powered-off screen can stall `simctl io`; one short try, and no file reads as off.
        simctl("io", udid, "screenshot", "--type=png", *screenshot_args(device), png, check=False, attempts=1, timeout=20)
        if os.path.exists(png):
            subprocess.run(["sips", "-s", "format", "bmp", png, "--out", bmp], check=True, capture_output=True)
            with open(bmp, "rb") as handle:
                if lit_share(handle.read()) > 0.002:
                    return True
        if time.monotonic() >= deadline:
            return False
        time.sleep(3)


def ensure_screen(udid: str, device: str) -> bool:
    """simctl cannot fold or unfold a Duo, and the simulator keeps its fold across
    boots. When the wrong screen is on, asks the person at the Mac to fold or unfold
    it in Device Hub. False (skip this set) when nobody can answer, so an unattended
    `refresh` still finishes."""
    if "display" not in DEVICES[device] or screen_is_on(udid, device):
        return True
    action = "Fold" if DEVICES[device].get("folded") else "Unfold"
    if not sys.stdin.isatty():
        print(f"  Skipping {device}: {action.lower()} the iPhone Duo in Device Hub and run "
              f"`marketing.py screenshots --device {device}` from a terminal.", flush=True)
        return False
    while True:
        input(f"  {action} \"{simulator_spec(device)['name']}\" in Device Hub, then press Return. ")
        if screen_is_on(udid, device):
            return True
        print("  That screen is still off.", flush=True)


def screenshot_args(device: str) -> list[str]:
    """`simctl io` options that pick the device's screen; none means the default display."""
    display = DEVICES[device].get("display")
    return [f"--display={display}"] if display else []


def shots_for(config: dict, device: str, only: set[str] | None = None) -> list[dict]:
    return [
        shot for shot in config.get("shots", [])
        if device in shot.get("devices", [device]) and (not only or shot["id"] in only)
    ]


def capture_screenshots(devices: list[str], appearances: list[str], only: str | None) -> None:
    """Launches the app on each shot's route and saves the screen. No taps needed."""
    config = load_config()
    os.makedirs(STAGE, exist_ok=True)
    shutil.copyfile(TITLES, os.path.join(STAGE, "titles.json"))
    wanted = set(only.split(",")) if only else None
    failed: list[str] = []
    for device in devices:
        udid = simulator_udid(device)
        if not ensure_screen(udid, device):
            shutdown_simulator(udid)
            continue
        bundle_id = install_app(udid)
        for appearance in appearances:
            prepare_simulator(udid, appearance)
            out_dir = raw_dir(device, appearance)
            os.makedirs(out_dir, exist_ok=True)
            for shot in shots_for(config, device, wanted):
                if not capture_shot(udid, bundle_id, device, appearance, shot, out_dir):
                    failed.append(f"{device} {appearance} {shot['id']}")
            simctl("terminate", udid, bundle_id, check=False)
        shutdown_simulator(udid)
    if failed:
        sys.exit(
            "Images never finished loading for: " + ", ".join(failed) + ". No screenshot was saved for them. "
            "Check the network and TMDB, then run `marketing.py screenshots --only <ids>` for those shots."
        )


# Written by the app's ImageReadiness on demo launches, inside its data container.
IMAGE_STATUS = os.path.join("tmp", "demo-images.json")
# How long one launch may take to draw every image before it's retried.
IMAGE_TIMEOUT = 45
CAPTURE_ATTEMPTS = 3
# Shortest wait after launch, so transitions and scroll positions finish even when
# the images were cached.
MIN_SETTLE = 3


def capture_record_path(out_dir: str, shot_id: str) -> str:
    return os.path.join(out_dir, f"{shot_id}.json")


def read_image_status(path: str) -> dict | None:
    try:
        with open(path, encoding="utf-8") as handle:
            return json.load(handle)
    except (OSError, ValueError):
        return None


def wait_for_images(
    status_path: str,
    min_wait: float,
    timeout: float = IMAGE_TIMEOUT,
    clock=time.monotonic,
    sleep=time.sleep,
) -> dict | None:
    """Polls the app's image status until every image on screen has drawn and
    `min_wait` has passed. Returns the settled status, or None on timeout."""
    start = clock()
    while clock() - start < timeout:
        status = read_image_status(status_path)
        if status and status.get("settled") and clock() - start >= min_wait:
            return status
        sleep(0.5)
    return None


def capture_shot(udid: str, bundle_id: str, device: str, appearance: str, shot: dict, out_dir: str) -> bool:
    """Launches one shot and saves it only once the app says every image has drawn.
    Retries a launch whose images don't arrive; never saves a placeholder screen.
    Writes `<id>.json` beside the PNG so the render stamp can vouch for it."""
    path = os.path.join(out_dir, f"{shot['id']}.png")
    record = capture_record_path(out_dir, shot["id"])
    for stale in (path, record):
        if os.path.exists(stale):
            os.remove(stale)
    container = subprocess.run(
        ["xcrun", "simctl", "get_app_container", udid, bundle_id, "data"],
        capture_output=True, text=True, timeout=60,
    ).stdout.strip()
    status_path = os.path.join(container, IMAGE_STATUS)
    for attempt in range(1, CAPTURE_ATTEMPTS + 1):
        simctl("terminate", udid, bundle_id, check=False)
        if os.path.exists(status_path):
            os.remove(status_path)
        simctl("launch", udid, bundle_id, env=demo_environment(shot))
        status = wait_for_images(status_path, shot.get("settle", MIN_SETTLE))
        if status is None:
            last = read_image_status(status_path) or {}
            print(f"  {device} {appearance} {shot['id']}: {last.get('pending', '?')} image(s) still loading "
                  f"after {IMAGE_TIMEOUT}s (attempt {attempt}/{CAPTURE_ATTEMPTS})", flush=True)
            continue
        simctl("io", udid, "screenshot", "--type=png", *screenshot_args(device), path)
        with open(record, "w", encoding="utf-8") as handle:
            json.dump({"imagesSettled": True, "shown": status.get("shown", 0)}, handle)
        print(f"  {device} {appearance} {shot['id']} ({status.get('shown', 0)} images)", flush=True)
        return True
    return False


def frame_jobs(config: dict, devices: list[str], appearances: list[str]) -> list[dict]:
    """One job per raw capture that has a caption. Order and numbering follow titles.json."""
    jobs = []
    for device in devices:
        width, height = DEVICES[device]["size"]
        for appearance in appearances:
            for number, shot in enumerate(shots_for(config, device), start=1):
                raw = os.path.join(raw_dir(DEVICES[device].get("raw_from", device), appearance), f"{shot['id']}.png")
                if not os.path.exists(raw) or not shot.get("caption"):
                    continue
                jobs.append({
                    "input": raw,
                    "output": os.path.join(OUTPUT, "appstore", device, appearance, f"{number:02d}-{shot['id']}.png"),
                    "caption": shot["caption"],
                    "subcaption": shot.get("subcaption", ""),
                    "width": width,
                    "height": height,
                    "device": device,
                    "appearance": appearance,
                })
    return jobs


def frame(config: dict, devices: list[str], appearances: list[str]) -> None:
    jobs = frame_jobs(config, devices, appearances)
    if not jobs:
        sys.exit("No raw screenshots yet. Run `marketing.py screenshots` first.")
    render_jobs(jobs)
    prune_frames(jobs)


def prune_frames(jobs: list[dict]) -> list[str]:
    """Remove framed PNGs this run didn't write from the folders it wrote to.

    Names carry the shot's position, so adding, removing, or reordering a shot in
    titles.json leaves the old names behind, and the App Store sync uploads every PNG
    in a folder. Returns the removed paths.
    """
    written: dict[str, set[str]] = {}
    for job in jobs:
        written.setdefault(os.path.dirname(job["output"]), set()).add(os.path.basename(job["output"]))
    removed = []
    for folder, names in written.items():
        for name in sorted(os.listdir(folder)):
            if name.endswith(".png") and name not in names:
                os.remove(os.path.join(folder, name))
                removed.append(os.path.join(folder, name))
    for path in removed:
        print(f"removed stale {os.path.relpath(path, ROOT)}", flush=True)
    return removed


def banner_jobs(config: dict, appearances: list[str]) -> list[dict]:
    """Header (brand art and wordmark, no app UI) and search art (phrase plus one
    phone, from the iPhone raw capture named in `search.shot`)."""
    header = config.get("header") or {}
    search = config.get("search") or {}
    if not header.get("wordmark") or not search.get("caption") or not search.get("shot"):
        sys.exit("titles.json needs `header.wordmark`, `search.caption`, and `search.shot`.")
    jobs = []
    for appearance in appearances:
        phone = os.path.join(raw_dir("iphone", appearance), f"{search['shot']}.png")
        if not os.path.exists(phone):
            sys.exit(f"Missing raw capture {os.path.relpath(phone, ROOT)}. Run `screenshots` first.")
        common = {"device": "iphone", "appearance": appearance}
        width, height = BANNERS["header"]
        jobs.append({
            **common,
            "kind": "header",
            "output": os.path.join(OUTPUT, "appstore", "header", f"header-{appearance}.png"),
            "caption": header["wordmark"],
            "subcaption": header.get("tagline", ""),
            "width": width,
            "height": height,
        })
        width, height = BANNERS["search"]
        jobs.append({
            **common,
            "kind": "search",
            "input": phone,
            "output": os.path.join(OUTPUT, "appstore", "header", f"search-{appearance}.png"),
            "caption": search["caption"],
            "subcaption": search.get("subcaption", ""),
            "width": width,
            "height": height,
        })
    return jobs


def motion_jobs(config: dict, appearances: list[str]) -> list[dict]:
    """Header video frames: the header art with film running along the strip, one
    PNG folder per appearance for `encode_header_motion`."""
    header = config.get("header") or {}
    if not header.get("wordmark"):
        sys.exit("titles.json needs `header.wordmark`.")
    width, height = BANNERS["header"]
    return [{
        "kind": "header-motion",
        "device": "iphone",
        "appearance": appearance,
        "output": os.path.join(OUTPUT, "appstore", "header", f"frames-{appearance}"),
        "caption": header["wordmark"],
        "subcaption": header.get("tagline", ""),
        "width": width,
        "height": height,
        "frames": HEADER_MOTION["seconds"] * HEADER_MOTION["fps"],
        "loops": HEADER_MOTION["loops"],
    } for appearance in appearances]


def header_motion_args(frames_dir: str, out_path: str) -> list[str]:
    """ffmpeg arguments for the header video: H.264 MP4 at the header size, no audio."""
    return [
        "-framerate", str(HEADER_MOTION["fps"]), "-i", os.path.join(frames_dir, "frame-%04d.png"),
        # Convert with the BT.709 matrix the tags below declare; ffmpeg's default
        # RGB-to-YUV matrix is BT.601, which shifts the brand colors. setparams
        # overrides the sRGB transfer tag the Mac's PNG frames carry.
        "-vf", "scale=out_color_matrix=bt709:out_range=tv,format=yuv420p,"
        "setparams=color_primaries=bt709:color_trc=bt709:colorspace=bt709",
        "-c:v", "libx264", "-profile:v", "high", "-preset", "slow", "-crf", "14", "-pix_fmt", "yuv420p",
        "-color_primaries", "bt709", "-color_trc", "bt709", "-colorspace", "bt709",
        "-an", "-movflags", "+faststart", out_path,
    ]


def encode_header_motion(jobs: list[dict]) -> None:
    """Encodes header-motion-<appearance>.mp4 from frames `render_jobs` drew on the
    Mac (SF Pro), and deletes the frames."""
    for job in jobs:
        out_path = os.path.join(OUTPUT, "appstore", "header", f"header-motion-{job['appearance']}.mp4")
        ffmpeg(*header_motion_args(job["output"], out_path))
        shutil.rmtree(job["output"])
        print(f"encoded {os.path.relpath(out_path, ROOT)}")


TMDB_IMAGES = "https://image.tmdb.org/t/p"
WATCH_GUIDES = os.path.join(ROOT, "SilverScreen", "Data", "Resources", "WatchGuides.json")


def event_art_sources(config: dict) -> dict:
    """TMDB image paths for the event art from `event` in titles.json: the guide's
    target backdrop (card) and poster (details page), and the posters of the
    titles named in `posters`, in that order, each looked up in the guide."""
    event = config.get("event") or {}
    with open(WATCH_GUIDES, encoding="utf-8") as handle:
        guides = json.load(handle)["guides"]
    guide = next((g for g in guides if g["id"] == event.get("guide")), None)
    if guide is None:
        sys.exit("titles.json `event.guide` must name a guide in WatchGuides.json.")
    by_title = {}
    for entry in guide["entries"]:
        by_title.setdefault(entry["title"], entry)
    missing = [title for title in event.get("posters", []) if not by_title.get(title, {}).get("posterPath")]
    if missing or not event.get("posters"):
        sys.exit(f"titles.json `event.posters` needs guide titles with posters; not found: {missing}")
    return {
        "card": guide["target"]["backdropPath"],
        "details": guide["target"]["posterPath"],
        "posters": [by_title[title]["posterPath"] for title in event["posters"]],
    }


def fetch_image(path: str, size: str, opener=None) -> str:
    """A TMDB image saved under output/event/sources, downloaded once."""
    local = os.path.join(OUTPUT, "event", "sources", size, path.lstrip("/"))
    if not os.path.exists(local):
        os.makedirs(os.path.dirname(local), exist_ok=True)
        request = urllib.request.Request(f"{TMDB_IMAGES}/{size}{path}", headers={"User-Agent": "SilverScreen-marketing/1.0"})
        # Written aside and moved into place, so a failed download never leaves a
        # partial file that later runs would take as cached.
        partial = local + ".part"
        with (opener or urllib.request.urlopen)(request, timeout=30) as response, open(partial, "wb") as out:
            out.write(response.read())
        os.replace(partial, local)
    return local


def event_jobs(sources: dict, fetch=fetch_image) -> list[dict]:
    """In-App Event card and details art: the target's key art behind a strip of
    the guide's posters. No text, because the App Store draws the event's name
    and description over it."""
    posters = [fetch(path, "w500") for path in sources["posters"]]
    return [{
        "kind": "event",
        "device": "iphone",
        "appearance": "dark",
        "inputs": [fetch(sources[name], "original"), *posters],
        "output": os.path.join(OUTPUT, "appstore", "event", f"event-{name}.png"),
        "caption": "",
        "width": width,
        "height": height,
    } for name, (width, height) in EVENT_MEDIA.items()]


def render_jobs(jobs: list[dict]) -> None:
    path = os.path.join(OUTPUT, "frame-jobs.json")
    os.makedirs(OUTPUT, exist_ok=True)
    with open(path, "w", encoding="utf-8") as handle:
        json.dump(jobs, handle, indent=2)
    run(["swift", os.path.join(ROOT, "scripts", "marketing_frame.swift"), path])


# MARK: - store copy

METADATA_LIMITS = {
    "name": 30,
    "subtitle": 30,
    "promotionalText": 170,
    "description": 4000,
    "keywords": 100,
    "whatsNew": 4000,
}
METADATA_FILES = {
    "name": "name.txt",
    "subtitle": "subtitle.txt",
    "promotionalText": "promotional-text.txt",
    "description": "description.txt",
    "keywords": "keywords.txt",
    # The version's "What's New in This Version": user-facing, shorter than TestFlight's
    # notes, with small fixes folded into "Bug fixes and other improvements".
    "whatsNew": "whats-new.txt",
}
# Other apps and services. Apple rejects store copy that names them.
OTHER_SERVICES = ("letterboxd", "trakt", "tv time", "justwatch", "imdb", "netflix", "hulu", "disney+", "prime video")
# Trademarks and platform words Apple does not allow as keywords. Award names are
# fine in the description, where they describe what the app shows.
KEYWORD_BANNED = {"oscar", "oscars", "academy", "emmy", "emmys", "bafta", "baftas", "tmdb", "app", "apple", "iphone", "ipad", "free"}
TMDB_ATTRIBUTION = "This product uses the TMDB API but is not endorsed or certified by TMDB."


def featured_titles(config: dict) -> list[str]:
    """Titles the `fresh` shots open, in shot order, named from the seeded library."""
    names = {(item.get("kind"), item.get("id")): item.get("title") for item in library_items(config.get("library", {}))}
    featured = []
    for shot in config.get("shots", []):
        if not shot.get("fresh"):
            continue
        for path in (shot.get("route") or {}).values():
            for route in path if isinstance(path, list) else []:
                key = ("movie", route["movieDetail"]["id"]) if "movieDetail" in route else (
                    ("tv", route["tvSeries"]["id"]) if "tvSeries" in route else None
                )
                name = names.get(key)
                if name and name not in featured:
                    featured.append(name)
    return featured


def join_titles(names: list[str]) -> str:
    if len(names) <= 2:
        return " and ".join(names)
    return ", ".join(names[:-1]) + ", and " + names[-1]


def render_metadata(config: dict) -> dict[str, str]:
    """Store copy with `{featured}` filled in, so new fresh shots mean new copy."""
    meta = config.get("metadata") or {}
    titles = featured_titles(config)
    fallback = "the year's biggest movie"
    values = {"{featured}": titles[0] if titles else fallback, "{featured_all}": join_titles(titles) or fallback}
    fields = {}
    for name in ("name", "subtitle", "promotionalText", "description", "whatsNew"):
        text = str(meta.get(name, ""))
        for placeholder, value in values.items():
            text = text.replace(placeholder, value)
        fields[name] = text
    fields["keywords"] = ",".join(word.strip() for word in meta.get("keywords", []))
    return fields


def metadata_problems(fields: dict[str, str]) -> list[str]:
    problems = []
    for name, limit in METADATA_LIMITS.items():
        if not fields.get(name):
            problems.append(f"{name} is empty")
        elif len(fields[name]) > limit:
            problems.append(f"{name} is {len(fields[name])} characters; the limit is {limit}")
    for name, text in fields.items():
        for service in OTHER_SERVICES:
            if re.search(rf"\b{re.escape(service)}\b", text, re.I):
                problems.append(f"{name} names another service ({service}); Apple rejects that")
    words = [word for word in fields.get("keywords", "").split(",") if word]
    taken = set(re.findall(r"[a-z0-9]+", (fields.get("name", "") + " " + fields.get("subtitle", "")).lower()))
    for word in words:
        if word.lower() in KEYWORD_BANNED:
            problems.append(f"keyword '{word}' is a trademark or platform word Apple does not allow")
        if word.lower() in taken:
            problems.append(f"keyword '{word}' is already in the name or subtitle; it wastes characters")
        if word != word.strip():
            problems.append(f"keyword '{word}' has spaces around it; they count toward the limit")
    if len(words) != len({word.lower() for word in words}):
        problems.append("keywords repeat a word")
    if TMDB_ATTRIBUTION not in fields.get("description", ""):
        problems.append("description is missing the TMDB attribution line TMDB's terms require")
    return problems


def write_metadata(config: dict) -> str:
    """Writes one paste-ready file per field plus a summary; exits on any problem."""
    fields = render_metadata(config)
    problems = metadata_problems(fields)
    if problems:
        sys.exit("Store copy needs fixes in titles.json `metadata`:\n  - " + "\n  - ".join(problems))
    out_dir = os.path.join(OUTPUT, "appstore", "metadata")
    os.makedirs(out_dir, exist_ok=True)
    for name, filename in METADATA_FILES.items():
        with open(os.path.join(out_dir, filename), "w", encoding="utf-8") as handle:
            handle.write(fields[name] + "\n")
    summary = ["# Store copy", ""]
    for name, filename in METADATA_FILES.items():
        summary += [f"## {name} ({len(fields[name])}/{METADATA_LIMITS[name]})", "", fields[name], ""]
    with open(os.path.join(out_dir, "metadata.md"), "w", encoding="utf-8") as handle:
        handle.write("\n".join(summary))
    print(f"Store copy in {os.path.relpath(out_dir, ROOT)} (all fields within Apple's limits)")
    return out_dir


# MARK: - render stamp

STAMP = "RENDERED.json"
# Store copy is synced as text, not drawn, so it doesn't make the images stale.
UNDRAWN_KEYS = ("metadata", "_readme", "refreshed", "appPreview")


def media_config_digest(config: dict) -> str:
    """Hash of everything in titles.json that changes what gets drawn."""
    import hashlib

    drawn = {key: value for key, value in config.items() if key not in UNDRAWN_KEYS}
    return hashlib.sha256(json.dumps(drawn, sort_keys=True).encode()).hexdigest()


def git_out(*args: str) -> str:
    return subprocess.run(["git", *args], cwd=ROOT, check=True, capture_output=True, text=True).stdout.strip()


def write_render_stamp(config: dict, output: str = OUTPUT) -> dict:
    """Records what a refresh drew from, so `release.py submit` can tell whether
    marketing/output matches the build being submitted. marketing/output is
    gitignored and per-checkout, so without this an old render uploads silently."""
    stamp = {
        "commit": git_out("rev-parse", "HEAD"),
        "appTree": git_out("rev-parse", "HEAD:SilverScreen"),
        "appDirty": bool(git_out("status", "--porcelain", "--", "SilverScreen")),
        "config": media_config_digest(config),
        "renderedAt": dt.datetime.now().isoformat(timespec="seconds"),
        "unconfirmed": unconfirmed_captures(config),
    }
    os.makedirs(output, exist_ok=True)
    with open(os.path.join(output, STAMP), "w", encoding="utf-8") as handle:
        json.dump(stamp, handle, indent=2)
        handle.write("\n")
    return stamp


def unconfirmed_captures(config: dict) -> list[str]:
    """Raw captures that frames are drawn from but that weren't confirmed to have
    every image loaded (`device/appearance/shot`). release.py submit refuses them."""
    missing = []
    for device in CAPTURE_DEVICES:
        for appearance in APPEARANCES:
            folder = raw_dir(device, appearance)
            for shot in shots_for(config, device):
                if not os.path.exists(os.path.join(folder, f"{shot['id']}.png")):
                    continue
                record = read_image_status(capture_record_path(folder, shot["id"])) or {}
                if not record.get("imagesSettled"):
                    missing.append(f"{device}/{appearance}/{shot['id']}")
    return missing


def clear_render_stamp(output: str = OUTPUT) -> None:
    """A partial render leaves marketing/output mixed, so it no longer vouches for one build."""
    path = os.path.join(output, STAMP)
    if os.path.exists(path):
        os.remove(path)
        print("Cleared the render stamp: run refresh before release.py submit (or submit with --accept-media).")


# MARK: - videos


def keep_ranges(duration: float, freezes: list[tuple[float, float]], hold: float = 0.8) -> list[tuple[float, float]]:
    """Spans of a clip to keep when every still stretch is cut down to `hold` seconds.

    XCUITest can stall for many seconds reading the app's accessibility tree between
    steps. On screen that is a frozen frame, so trimming freezes removes the stall and
    keeps a short beat where the tour meant to pause.
    """
    keep, cursor = [], 0.0
    for start, end in sorted(freezes):
        cut_from = start + hold
        if end - cut_from <= 0.05 or cut_from <= cursor:
            continue
        keep.append((cursor, cut_from))
        cursor = end
    keep.append((cursor, duration))
    return [(round(a, 3), round(b, 3)) for a, b in keep if b - a > 0.05]


def parse_freezes(ffmpeg_log: str, duration: float) -> list[tuple[float, float]]:
    """freezedetect's start/end pairs; a freeze still running at the end runs to `duration`."""
    starts = [float(v) for v in re.findall(r"freeze_start: ([\d.]+)", ffmpeg_log)]
    ends = [float(v) for v in re.findall(r"freeze_end: ([\d.]+)", ffmpeg_log)]
    ends += [duration] * (len(starts) - len(ends))
    return list(zip(starts, ends))


def media_duration(path: str) -> float:
    return float(subprocess.check_output(
        ["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", path], text=True
    ).strip())


def ffmpeg(*args: str) -> None:
    run(["ffmpeg", "-loglevel", "error", "-y", *args])


def encode_clip(source: str, clip_id: str, out_dir: str, width: int) -> str:
    """MP4 (H.264) and WebM (VP9) at constant 30 fps, plus a poster frame, all muted."""
    base = os.path.join(out_dir, clip_id)
    cut = f"{base}.cut.mp4"
    ffmpeg("-i", source, "-vf", f"fps=30,scale={width}:-2:flags=lanczos", "-an", "-c:v", "libx264",
           "-preset", "veryfast", "-crf", "14", "-pix_fmt", "yuv420p", cut)

    duration = media_duration(cut)
    detect = subprocess.run(
        ["ffmpeg", "-hide_banner", "-i", cut, "-vf", "freezedetect=n=0.002:d=1", "-f", "null", "-"],
        capture_output=True, text=True,
    )
    spans = keep_ranges(duration, parse_freezes(detect.stderr, duration))
    keep = "+".join(f"between(t,{a},{b})" for a, b in spans)
    ffmpeg("-i", cut, "-vf", f"select='{keep}',setpts=N/30/TB", "-an", "-c:v", "libx264", "-preset", "slow",
           "-crf", "20", "-pix_fmt", "yuv420p", "-movflags", "+faststart", f"{base}.mp4")
    os.remove(cut)
    ffmpeg("-i", f"{base}.mp4", "-c:v", "libvpx-vp9", "-b:v", "0", "-crf", "34", "-row-mt", "1", "-an", f"{base}.webm")
    ffmpeg("-ss", "0.6", "-i", f"{base}.mp4", "-frames:v", "1", "-q:v", "3", f"{base}.jpg")
    return f"{base}.mp4"


def app_preview(clips: list[str], out_path: str) -> None:
    """App Store app preview for 6.9" iPhones: 886x1920, 30 fps, 15-30 s, silent stereo AAC."""
    listing = os.path.join(os.path.dirname(out_path), "concat.txt")
    with open(listing, "w", encoding="utf-8") as handle:
        handle.writelines(f"file '{clip}'\n" for clip in clips)
    ffmpeg(
        "-f", "concat", "-safe", "0", "-i", listing,
        "-f", "lavfi", "-i", "anullsrc=channel_layout=stereo:sample_rate=44100",
        "-t", "30", "-shortest",
        "-vf", "scale=886:1920:force_original_aspect_ratio=decrease,pad=886:1920:(ow-iw)/2:(oh-ih)/2,fps=30",
        "-c:v", "libx264", "-profile:v", "high", "-crf", "18", "-pix_fmt", "yuv420p",
        "-c:a", "aac", "-b:a", "256k", "-movflags", "+faststart", out_path,
    )
    os.remove(listing)


def tour_clips(config: dict, device: str) -> list[dict]:
    return [clip for clip in config.get("tour", []) if device in clip.get("devices", [device])]


def encode_tour(out_dir: str, device: str, width: int) -> None:
    """Encodes each recorded clip, in tour order, plus the App Store preview."""
    recorded = [
        clip for clip in tour_clips(load_config(), device)
        if os.path.exists(os.path.join(out_dir, f"{clip['id']}.mov"))
    ]
    if not recorded:
        sys.exit("No recorded clips. Run `marketing.py videos` first.")
    clips = [encode_clip(os.path.join(out_dir, f"{clip['id']}.mov"), clip["id"], out_dir, width) for clip in recorded]
    if device == "iphone":
        app_preview(clips, os.path.join(out_dir, "appstore-preview.mp4"))
    print(f"Clips in {os.path.relpath(out_dir, ROOT)}")


class ClipRecorder:
    """Answers the tour test's file handshake: records `<id>.mov` from `<id>.begin`
    to `<id>.end`, so each clip is its own file and needs no timestamp math."""

    def __init__(self, udid: str, signals: str, out_dir: str):
        self.udid, self.signals, self.out_dir = udid, signals, out_dir
        self.recorder: subprocess.Popen | None = None
        self.current: str | None = None
        self.handled: set[str] = set()

    def poll(self) -> None:
        if not os.path.isdir(self.signals):
            return
        for name in sorted(os.listdir(self.signals)):
            if name in self.handled:
                continue
            clip, _, step = name.rpartition(".")
            if step == "begin":
                self.handled.add(name)
                self.start(clip)
            elif step == "end" and clip == self.current:
                self.handled.add(name)
                self.stop()

    def start(self, clip: str) -> None:
        self.current = clip
        self.recorder = subprocess.Popen(
            ["xcrun", "simctl", "io", self.udid, "recordVideo", "--codec=h264", "--force",
             os.path.join(self.out_dir, f"{clip}.mov")],
            stderr=subprocess.PIPE, text=True,
        )
        for line in self.recorder.stderr:
            if "Recording started" in line:
                break
        open(os.path.join(self.signals, f"{clip}.go"), "w").close()
        print(f"  recording {clip}", flush=True)

    def stop(self) -> None:
        if self.recorder:
            self.recorder.send_signal(signal.SIGINT)
            self.recorder.wait(timeout=60)
        open(os.path.join(self.signals, f"{self.current}.done"), "w").close()
        self.recorder, self.current = None, None


def record_tour(device: str, appearance: str, width: int, reuse: bool = False) -> None:
    out_dir = os.path.join(OUTPUT, "video", device, appearance)
    if reuse:
        encode_tour(out_dir, device, width)
        return

    udid = simulator_udid(device)
    build_for_testing(udid)
    prepare_simulator(udid, appearance)
    os.makedirs(out_dir, exist_ok=True)
    for stale in os.listdir(out_dir):
        if stale.endswith((".mov", ".json")):
            os.remove(os.path.join(out_dir, stale))

    staged_out = os.path.join(STAGE, "out")
    shutil.rmtree(staged_out, ignore_errors=True)
    os.makedirs(staged_out)
    recorder = ClipRecorder(udid, staged_out, out_dir)
    outcome: dict = {}

    def play() -> None:
        try:
            ui_test(udid, "test_playTour", out_dir, f"tour-{device}-{appearance}.log", clear_stage=False)
        except SystemExit as error:
            outcome["failure"] = error

    test = threading.Thread(target=play)
    test.start()
    while test.is_alive():
        recorder.poll()
        time.sleep(0.1)
    if recorder.current:
        recorder.stop()
    shutdown_simulator(udid)

    encode_tour(out_dir, device, width)
    if "failure" in outcome:
        print("The tour stopped early; only the clips above were recorded.")
        raise outcome["failure"]


# MARK: - config


def load_config(path: str = TITLES) -> dict:
    with open(path, encoding="utf-8") as handle:
        return json.load(handle)


def write_config(config: dict, path: str = TITLES) -> None:
    with open(path, "w", encoding="utf-8") as handle:
        json.dump(config, handle, indent=2, ensure_ascii=False)
        handle.write("\n")


def featured_keys(config: dict) -> set[tuple]:
    keys = {(item.get("kind"), item.get("id")) for item in library_items(config.get("library", {}))}
    for shot in config.get("shots", []) + config.get("tour", []):
        for path in (shot.get("route") or {}).values():
            if not isinstance(path, list):
                continue
            for route in path:
                if "movieDetail" in route:
                    keys.add(("movie", route["movieDetail"]["id"]))
                if "tvSeries" in route:
                    keys.add(("tv", route["tvSeries"]["id"]))
    return keys


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="command", required=True)

    p_suggest = sub.add_parser("suggest", help="shortlist current TMDB hits")
    p_suggest.add_argument("--limit", type=int, default=15)
    p_suggest.add_argument("--any-language", action="store_true")

    sub.add_parser("hydrate", help="refresh library metadata in titles.json from TMDB")

    for name, help_text in (
        ("screenshots", "capture raw screenshots on the marketing simulators"),
        ("frame", "caption raw screenshots at App Store sizes"),
    ):
        command = sub.add_parser(name, help=help_text)
        choices = CAPTURE_DEVICES if name == "screenshots" else list(DEVICES)
        command.add_argument("--device", choices=[*choices, "all"], default="all")
        command.add_argument("--appearance", choices=[*APPEARANCES, "all"], default="all")
        if name == "screenshots":
            command.add_argument("--only", help="comma-separated shot ids")

    sub.add_parser("metadata", help="render and check the store copy")
    p_refresh = sub.add_parser("refresh", help="screenshots, frame, header, and store copy in one go")
    p_refresh.add_argument("--videos", action="store_true", help="also record the website tour")

    p_header = sub.add_parser("header", help="product page header and search results art")
    p_header.add_argument("--appearance", choices=[*APPEARANCES, "all"], default="all")
    p_header.add_argument("--motion", action="store_true", help="also render the looping header video")

    sub.add_parser("event", help="In-App Event card and details art")

    p_videos = sub.add_parser("videos", help="record and encode the website tour")
    p_videos.add_argument("--device", choices=VIDEO_DEVICES, default="iphone")
    p_videos.add_argument("--appearance", choices=list(APPEARANCES), default="dark")
    p_videos.add_argument("--width", type=int, default=720, help="website clip width in pixels")
    p_videos.add_argument("--reuse", action="store_true", help="re-cut the last recording without recording again")

    args = parser.parse_args(argv)
    if args.command == "suggest":
        base, token = read_connection()
        if token is None:
            print("Using the TMDB proxy, which has no trending feeds: showing now playing and popular.")
        get = make_tmdb(token, base=base)
        rows = suggest(get, dt.date.today().isoformat(), not args.any_language, args.limit, trending=token is not None)
        print_suggestions(rows, featured_keys(load_config()))
    elif args.command == "hydrate":
        config = load_config()
        base, token = read_connection()
        count = hydrate(config, make_tmdb(token, base=base))
        write_config(config)
        print(f"Refreshed {count} titles in {os.path.relpath(TITLES, ROOT)}.")
    elif args.command in ("screenshots", "frame"):
        clear_render_stamp()
        everything = CAPTURE_DEVICES if args.command == "screenshots" else list(DEVICES)
        devices = everything if args.device == "all" else [args.device]
        appearances = list(APPEARANCES) if args.appearance == "all" else [args.appearance]
        if args.command == "screenshots":
            capture_screenshots(devices, appearances, args.only)
        else:
            frame(load_config(), devices, appearances)
            # New screenshots go out with matching copy.
            write_metadata(load_config())
    elif args.command == "metadata":
        write_metadata(load_config())
    elif args.command == "refresh":
        clear_render_stamp()
        capture_screenshots(CAPTURE_DEVICES, list(APPEARANCES), None)
        frame(load_config(), list(DEVICES), list(APPEARANCES))
        render_jobs(banner_jobs(load_config(), list(APPEARANCES)))
        write_metadata(load_config())
        if args.videos:
            record_tour("iphone", "dark", 720)
        write_render_stamp(load_config())
    elif args.command == "event":
        render_jobs(event_jobs(event_art_sources(load_config())))
    elif args.command == "header":
        clear_render_stamp()
        appearances = list(APPEARANCES) if args.appearance == "all" else [args.appearance]
        config = load_config()
        jobs = banner_jobs(config, appearances)
        motion = []
        if args.motion:
            if not shutil.which("ffmpeg"):
                sys.exit("header --motion needs ffmpeg: brew install ffmpeg")
            motion = motion_jobs(config, appearances)
            for job in motion:
                shutil.rmtree(job["output"], ignore_errors=True)
        # One Swift run draws the stills and the video frames.
        render_jobs(jobs + motion)
        encode_header_motion(motion)
    elif args.command == "videos":
        if not shutil.which("ffmpeg"):
            sys.exit("videos needs ffmpeg: brew install ffmpeg")
        record_tour(args.device, args.appearance, args.width, args.reuse)
    return 0


if __name__ == "__main__":
    sys.exit(main())
