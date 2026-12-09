#!/usr/bin/env python3
"""Puts an album an artist sent us on Rádió Nyócker. Run it on the Mac.

    python3 tools/radio_add.py lego-lassi-lego-lassi ~/Downloads/LegoLassi \
        --rights "Licensed to Nyócker by Lego Lassi, December 2026"

The first argument is the album's id in Nyocker/content.json (its artist, title, colour and
venue lines are taken from there). For a new album, also pass --artist, --album and --meta.

What it does:
  1. Reads the audio files in the folder in name order (wav, aiff, flac, mp3, m4a), and a
     cover picture if there is one (cover.jpg or any .jpg/.png). If the album already has a
     tracklist with the same number of songs, its titles are kept; otherwise they come from
     the file names: "01 - Kecske.wav" becomes "Kecske".
  2. Turns wav, aiff and flac into 256 kbps AAC with macOS's own afconvert.
  3. Uploads the songs and cover to the "radio" release of the audio repository on GitHub.
  4. Writes the album, with its songs, into docs/radio.json (the live list the app reads)
     and Nyocker/content.json (the list the next app build ships with), then commits and pushes.

Keep the artist's written permission. App Review may ask for it.
"""
import argparse
import datetime as dt
import json
import pathlib
import re
import subprocess
import sys
import tempfile
import unicodedata

ROOT = pathlib.Path(__file__).resolve().parent.parent
CONTENT = ROOT / "Nyocker" / "content.json"
LIVE = ROOT / "docs" / "radio.json"
AUDIO = {".wav", ".aif", ".aiff", ".flac", ".mp3", ".m4a", ".aac"}
KEEP = {".mp3", ".m4a", ".aac"}  # Already compressed: uploaded as they are.
TAG = "radio"


def run(*cmd, capture=False):
    result = subprocess.run(cmd, check=True, text=True, capture_output=capture)
    return result.stdout if capture else None


def slug(text):
    text = unicodedata.normalize("NFKD", text).encode("ascii", "ignore").decode().lower()
    return re.sub(r"[^a-z0-9]+", "-", text).strip("-")


def natural(path):
    return [int(part) if part.isdigit() else part.lower() for part in re.split(r"(\d+)", path.name)]


def title_from(path, artist):
    name = path.stem
    name = re.sub(r"^\s*\d+[\s.\-_)]*", "", name)  # "01 - ", "1. ", "03_"
    if artist and name.lower().startswith(artist.lower()):
        name = name[len(artist):].lstrip(" -_–")
    return name.replace("_", " ").strip() or path.stem


def seconds_of(path):
    info = run("afinfo", str(path), capture=True)
    match = re.search(r"estimated duration:\s*([\d.]+)", info)
    return max(int(round(float(match.group(1)))), 1) if match else 1


def write_json(path, data):
    text = path.read_text(encoding="utf-8") if path.exists() else ""
    indent = 1 if text.startswith("{\n \"") else 2
    path.write_text(json.dumps(data, ensure_ascii=False, indent=indent) + "\n", encoding="utf-8")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("id", help="album id, e.g. lego-lassi-lego-lassi")
    parser.add_argument("folder", type=pathlib.Path, help="folder with the artist's audio files")
    parser.add_argument("--rights", required=True, help='e.g. "Licensed to Nyócker by the artist, December 2026"')
    parser.add_argument("--artist")
    parser.add_argument("--album")
    parser.add_argument("--meta", help="one line about the album")
    parser.add_argument("--color", default="#CC9F53", help="record label colour for a new album")
    parser.add_argument("--url", help="the artist's own page (https)")
    parser.add_argument("--repo", default="mihaivasiu-cmyk/nyocker",
                        help="public GitHub repository whose 'radio' release holds the audio")
    parser.add_argument("--no-push", action="store_true", help="write the lists but don't commit and push")
    parser.add_argument("--titles-from-files", action="store_true",
                        help="name the songs after the files even when the album already has a tracklist")
    args = parser.parse_args()

    if not re.fullmatch(r"[a-z0-9-]+", args.id):
        sys.exit("The id may only have lower-case letters, digits and dashes.")
    files = sorted((p for p in args.folder.expanduser().iterdir() if p.suffix.lower() in AUDIO), key=natural)
    if not files:
        sys.exit(f"No audio files in {args.folder}")

    if json.loads(run("gh", "repo", "view", args.repo, "--json", "isPrivate", capture=True))["isPrivate"]:
        print(f"Warning: {args.repo} is private, so the app can't play its files. Use a public repository "
              "(--repo) or make this one public.", file=sys.stderr)

    content = json.loads(CONTENT.read_text(encoding="utf-8"))
    known = next((r for r in content["radio"] if r["id"] == args.id), None)
    if not known and not (args.artist and args.album and args.meta):
        sys.exit(f"{args.id} isn't in content.json yet: add --artist, --album and --meta.")
    album = dict(known or {"id": args.id, "color": args.color})
    for key, value in (("artist", args.artist), ("release", args.album), ("meta", args.meta), ("url", args.url)):
        if value:
            album[key] = value
    album["rights"] = args.rights

    folder = args.folder.expanduser()
    pictures = sorted(p for p in folder.iterdir() if p.suffix.lower() in {".jpg", ".jpeg", ".png"})
    picture = next((p for p in pictures if p.stem.lower() in {"cover", "folder", "front"}), pictures[0] if pictures else None)
    listed = (known or {}).get("tracks") or []
    keep_titles = len(listed) == len(files) and not args.titles_from_files
    if listed and not keep_titles and not args.titles_from_files:
        print(f"The album lists {len(listed)} songs but the folder has {len(files)}: naming them after the files.")

    base = f"https://github.com/{args.repo}/releases/download/{TAG}"
    tracks = []
    with tempfile.TemporaryDirectory() as work:
        ready = []
        if picture:
            cover = pathlib.Path(work) / f"{args.id}-cover.jpg"
            if picture.suffix.lower() == ".png":
                run("sips", "-s", "format", "jpeg", "-Z", "1400", str(picture), "--out", str(cover))
            else:
                run("sips", "-Z", "1400", str(picture), "--out", str(cover))
            ready.append(cover)
            album["cover"] = f"{base}/{cover.name}"
        for number, source in enumerate(files, start=1):
            title = listed[number - 1]["title"] if keep_titles else title_from(source, album["artist"])
            extension = source.suffix.lower() if source.suffix.lower() in KEEP else ".m4a"
            target = pathlib.Path(work) / f"{args.id}-{number:02d}{extension}"
            if source.suffix.lower() in KEEP:
                target.write_bytes(source.read_bytes())
            else:
                print(f"Converting {source.name}")
                run("afconvert", "-f", "m4af", "-d", "aac", "-b", "256000", "-q", "127", str(source), str(target))
            ready.append(target)
            tracks.append({"title": title, "seconds": seconds_of(target), "url": f"{base}/{target.name}"})

        if subprocess.run(["gh", "release", "view", TAG, "-R", args.repo], capture_output=True).returncode != 0:
            run("gh", "release", "create", TAG, "-R", args.repo, "--title", "Rádió Nyócker audio",
                "--notes", "Albums played on Rádió Nyócker, each with the artist's written permission.")
        print(f"Uploading {len(ready)} files")
        run("gh", "release", "upload", TAG, *map(str, ready), "-R", args.repo, "--clobber")

    album["tracks"] = tracks

    # The list the next build ships with.
    content["radio"] = [album if r["id"] == args.id else r for r in content["radio"]]
    if not known:
        content["radio"].append(album)
    write_json(CONTENT, content)

    # The live list: every album that can play, in content.json's order.
    live = json.loads(LIVE.read_text(encoding="utf-8")) if LIVE.exists() else {"items": []}
    playable = {r["id"]: r for r in live["items"]}
    playable[args.id] = album
    order = [r["id"] for r in content["radio"]]
    items = sorted(playable.values(), key=lambda r: order.index(r["id"]) if r["id"] in order else len(order))
    write_json(LIVE, {"version": 1, "updated": dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
                      "items": items})

    for track in tracks:
        print(f"  {track['title']}  ({track['seconds']} s)")
    if args.no_push:
        print("Written. Commit docs/radio.json and Nyocker/content.json when ready.")
        return
    run("git", "-C", str(ROOT), "add", str(LIVE), str(CONTENT))
    run("git", "-C", str(ROOT), "commit", "-m", f"Radio: {album['artist']} – {album['release']}")
    run("git", "-C", str(ROOT), "push")
    print(f"{album['artist']} – {album['release']} is on Rádió Nyócker.")
    if not picture:
        print("No cover in the folder: the app shows the record's colour until one is added.")


if __name__ == "__main__":
    main()
