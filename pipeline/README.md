# Nyócker news and events

`feeds.yml` runs every 3 hours and publishes `docs/news.json` and `docs/events.json`,
which the app reads. Editing any file below also triggers a run.

## Add an event

Add a row to `pipeline/events.csv`:

| Column | Example | Notes |
|---|---|---|
| date | 2026-11-04 | Required |
| time | 19:00 | Budapest time |
| title | Jü live | Required |
| venue | Gólya | Required |
| spot | golya | Optional. The spot's `id` in `Nyocker/content.json`, which adds the On map button |
| link | https://www.facebook.com/events/123/ | Optional, must start with https:// |
| note | Free entry | Optional, in our own words |

Past events disappear by themselves.

To keep the list in a Google Sheet instead, use the same columns, publish the sheet as
CSV, and save that address as the repository variable `EVENTS_SHEET_URL`.

## Weekly check, about 20 minutes

1. Look through the venues' Facebook pages and Magyar Narancs's weekly listing.
2. Add each event by hand, with a link to the original.

Never automate this. Meta's and Concert Budapest's terms both forbid automated collection.

## Add a venue's calendar feed

If a venue offers an iCal address, add it to `pipeline/event_feeds.json`.

## Where news comes from

Every run reads three trusted feeds (Józsefváros, Telex, 24.hu) and searches Bing News in
Hungarian, English and German for: Józsefváros, VIII. kerület, 1081 Budapest, Népszínház utca,
Blaha Lujza tér, Teleki tér, Nyócker, 8th district / District VIII Budapest, 8. Bezirk Budapest.
The searches are listed in `SEARCHES` in `collect.py`.

A found story publishes by itself when its headline names the district (`DISTRICT` in
`collect.py`), unless it is about a missing person, a death or violence (`SENSITIVE`): those,
and every story whose headline doesn't name the district, wait in `docs/review.md`.

## Approve news

Open `docs/review.md` and change `[ ]` to `[x]` to publish a story, or to `[n]` to drop it.
To remove a published story for good, add its link to `pipeline/blocked.txt`.

## Link stories and events to places

`places.py` tags each news story with the map spots its headline names (`spots`), and fills in
an event's `spot` from its venue name when the list leaves it empty. Venue pages in the app then
show those stories and events, and the News tab shows a button for each place.

The names come from `aliases` on each spot in `Nyocker/content.json`. A name matches at the start
of a word and must be written with a capital letter, so Hungarian endings work ("Gólyában",
"Teleki téren") but the bird doesn't ("gólya"). Avoid aliases that are everyday words.

After editing aliases, re-tag the saved feeds with `python3 pipeline/places.py`.
