#!/usr/bin/env python3
"""Checks that the shared content hangs together. Run: python3 tools/check_content.py

Every spot has a page, every link between spots, events, radio and news points at
something real, Bandcamp IDs are valid, and the desktop app's copies are current.
Exits with 1 and a list of problems if anything is off.
"""
import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
STATUSES = {"open", "temporarily_closed", "closed", "historical", "unconfirmed"}


def read(path):
    return json.loads((ROOT / path).read_text(encoding="utf-8"))


def check():
    problems = []
    content, pages = read("Nyocker/content.json"), read("Nyocker/discover.json")
    ids = [s["id"] for s in content["spots"]]
    spots = set(ids)
    if len(spots) != len(ids):
        problems.append("duplicate spot ids")

    for spot in content["spots"]:
        if spot.get("discover") not in pages:
            problems.append(f"{spot['id']}: no Discover page")
        if spot.get("events") and not spot["events"].startswith("https://"):
            problems.append(f"{spot['id']}: events link is not https")
    for key, page in pages.items():
        if key not in spots:
            problems.append(f"page {key}: no spot")
        status = (page.get("profile") or {}).get("status")
        if status and status not in STATUSES:
            problems.append(f"page {key}: unknown status {status}")
        urls = [l["url"] for l in page.get("links", [])] + [(page.get("profile") or {}).get("website") or "https://"]
        problems += [f"page {key}: link is not https: {u}" for u in urls if not u.startswith("https://")]

    for event in content["events"]:
        if event.get("spot") not in spots:
            problems.append(f"regular {event['id']}: unknown spot {event.get('spot')}")
    radio = content["radio"]
    if (ROOT / "docs/radio.json").exists():
        radio = radio + read("docs/radio.json")["items"]
    for release in radio:
        if not re.fullmatch(r"[a-z0-9-]+", release.get("id", "")):
            problems.append(f"radio {release['release']}: id must be lower-case letters, digits and dashes")
        for key in ("cover", "url"):
            if release.get(key) and not release[key].startswith("https://"):
                problems.append(f"radio {release['release']}: {key} must be https")
        if any(t.get("url") and not t["url"].startswith("https://") for t in release.get("tracks", [])):
            problems.append(f"radio {release['release']}: song files must be https")
        if not release.get("label") or not isinstance(release.get("year"), int):
            problems.append(f"radio {release['release']}: needs a label and a year")
        if not release.get("tracks") or any(t["seconds"] <= 0 or not t["title"] for t in release["tracks"]):
            problems.append(f"radio {release['release']}: needs a tracklist with titles and lengths")
        for heard in release.get("heard", []):
            if heard["spot"] not in spots:
                problems.append(f"radio {release['release']}: unknown spot {heard['spot']}")
            if not heard.get("source"):
                problems.append(f"radio {release['release']}: venue line without a source")

    for path in ("docs/news.json", "Nyocker/news-seed.json"):
        for story in read(path)["items"]:
            problems += [f"{path} {story['id']}: unknown spot {s}" for s in story.get("spots", []) if s not in spots]
    for path in ("docs/events.json", "Nyocker/events-seed.json"):
        for event in read(path)["items"]:
            if event.get("spot") and event["spot"] not in spots:
                problems.append(f"{path} {event['id']}: unknown spot {event['spot']}")

    # build.rs copies these at build time; a stale copy means the browser preview shows old data.
    # The saved feeds are left out: the pipeline refreshes docs/ every few hours on its own.
    for source, copy in (("Nyocker/content.json", "content.json"), ("Nyocker/discover.json", "discover.json")):
        target = ROOT / "desktop/web/data" / copy
        if target.exists() and target.read_bytes() != (ROOT / source).read_bytes():
            problems.append(f"desktop/web/data/{copy} is older than {source}")
    return problems


if __name__ == "__main__":
    found = check()
    print("\n".join(found) if found else "Content OK")
    sys.exit(1 if found else 0)
