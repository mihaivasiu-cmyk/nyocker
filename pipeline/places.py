#!/usr/bin/env python3
"""Links news stories and events to the map's spots.

Each spot in Nyocker/content.json can list `aliases`: the names headlines and
listings use for it. A name matches at the start of a word, written with a
capital letter, so Hungarian endings still match ("Gólyában", "Teleki téren")
while everyday words don't ("gólya", the bird). When two names overlap, the
longer wins, so "Kis Lumen" is Kis Lumen and not Lumen.

Run this file to re-tag the saved feeds after editing aliases:
    python3 pipeline/places.py
"""
import json
import pathlib
import re

ROOT = pathlib.Path(__file__).resolve().parent.parent


def load(root=ROOT):
    content = json.loads((root / "Nyocker/content.json").read_text(encoding="utf-8"))
    return [(alias, spot["id"]) for spot in content["spots"] for alias in spot.get("aliases", [])]


def stem(alias):
    """A final a or e lengthens before an ending: Gólya, Gólyában; Turbina, Turbinánál."""
    last = {"a": "[aá]", "e": "[eé]"}.get(alias[-1:].lower())
    return re.escape(alias[:-1]) + last if last else re.escape(alias)


class Matcher:
    def __init__(self, aliases):
        # Longest first, so a longer name claims its words before a shorter one can.
        self.patterns = [(re.compile(r"(?<!\w)" + stem(alias), re.I), spot)
                         for alias, spot in sorted(aliases, key=lambda a: -len(a[0]))]

    def spots(self, text):
        """Spot ids named in the text, in the order they appear."""
        taken, found = [], []
        for pattern, spot in self.patterns:
            for match in pattern.finditer(text or ""):
                start, end = match.span()
                if not match.group()[0].isupper() or any(start < b and a < end for a, b in taken):
                    continue
                taken.append((start, end))
                found.append((start, spot))
        ordered = []
        for _, spot in sorted(found):
            if spot not in ordered:
                ordered.append(spot)
        return ordered


def tag_story(story, matcher):
    """Sets `spots` from the headline, so a story always reflects the current aliases."""
    story = {k: v for k, v in story.items() if k != "spots"}
    spots = matcher.spots(story.get("title"))
    if spots:
        story["spots"] = spots
    return story


def tag_event(event, matcher):
    """Fills in `spot` from the venue name when the list left it empty."""
    if event.get("spot"):
        return event
    spots = matcher.spots(f"{event.get('venue', '')} {event.get('note', '')}")
    return {**event, "spot": spots[0]} if spots else event


def retag(path, tag, matcher):
    data = json.loads(path.read_text(encoding="utf-8"))
    items = [tag(item, matcher) for item in data["items"]]
    if items != data["items"]:
        data["items"] = items
        path.write_text(json.dumps(data, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
        return True
    return False


if __name__ == "__main__":
    matcher = Matcher(load())
    for name, tag in [("docs/news.json", tag_story), ("Nyocker/news-seed.json", tag_story),
                      ("docs/events.json", tag_event), ("Nyocker/events-seed.json", tag_event)]:
        path = ROOT / name
        if path.exists():
            print(name, "updated" if retag(path, tag, matcher) else "unchanged")
