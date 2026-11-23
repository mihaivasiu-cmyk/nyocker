# Nyócker engineering review

**Reviewed:** 23 November 2026  
**Project shape:** SwiftUI iOS app + Tauri 2 desktop app, with shared JSON content and a static web frontend.

## What is already working well
- Clear product concept: map, events, news, radio and venue-specific editorial pages.
- `Nyocker/content.json` and `Nyocker/discover.json` are shared content sources for iOS and desktop.
- All 43 map pins have a matching Discover page.
- The map supports category filters, pin selection, list view, walking routes and saved progress.
- The desktop app already embeds Bandcamp's official EmbeddedPlayer in an in-app iframe sheet.
- Venue pages have a distinctive editorial voice.

## Changes made in this pass
1. Native Bandcamp playback now uses Bandcamp's official embedded player inside a `WKWebView` sheet. Release IDs are validated; audio remains hosted by Bandcamp.
2. Desktop Bandcamp IDs are validated before URL construction; the iframe explicitly allows media playback.
3. Optional `verifiedAt` metadata is displayed in both iOS and desktop Discover pages.
4. Seven venue profiles gained first-party visitor details: Lumen, Kis Lumen, Teleki Market, Füvészkert, Fiumei Cemetery, Józsefvárosi Museum and Humana Vintage.
5. Added a full 43-pin inventory and a source-coverage document.

## Second pass: Nyócker as a cultural platform (23 November 2026)
1. **Venues tie everything together.** A venue page now shows what's coming up there (live feed and regulars), radio picks by artists who played there (with a Play button), news stories that name it, and its three nearest neighbours. Events, news and radio can all jump to a venue's page.
2. **News and events are linked automatically.** `pipeline/places.py` matches headlines and venue names against each spot's `aliases` (see `pipeline/README.md`). It is tested in `pipeline/test_places.py` and runs inside both collectors.
3. **Radio and places.** Releases carry `heard`: sourced lines about where the artist played in the district. They appear on the Radio tab, in the playlist and on venue pages.
4. **The desktop app catches up with iOS.** It now has a persistent radio dock that keeps playing across tabs, status labels, a searchable list, and the full venue page. It also fixes a bug where the Bandcamp ID check (`/^(track|album)=\\d+$/`) rejected every release, so desktop playback never started.
5. **Content tooling.** `tools/discover_pages.py` merges `tools/venue_updates.json`, so regenerating no longer wipes verified profiles. `tools/check_content.py` validates cross-references and runs in CI.
6. **New pin: Turbina** (Vajdahunyad utca 4), already present in the events feed and the venue where two radio acts played.

Verified: iOS simulator build succeeds (Xcode 14, iOS 15 target). 25 pipeline tests pass. The desktop UI was exercised in headless Chrome (19 scripted checks). Not yet tested: Bandcamp playback in the dock on a real iPhone, and the desktop dock inside the Tauri webview.

## Priorities
### High
- Add structured venue fields (`status`, `statusCheckedAt`, `hours`, `website`, `phone`, `instagram`, `accessibility`, `priceLevel`, `photoCredits`) rather than burying all practical information in prose.
- Replace the single `old` boolean with lifecycle values such as `open`, `temporarily_closed`, `closed`, `historical` and `unconfirmed`.
- Build reusable venue-detail components so iOS and desktop stay consistent.
- Add automated checks for broken official links, missing Discover keys and invalid player IDs.
- Add image galleries with explicit credits/licences and local caching; avoid hotlinking arbitrary image-search results.
### Medium
- Improve Dynamic Type, VoiceOver labels, touch targets, contrast and desktop keyboard navigation.
- Add search across names, descriptions and Discover content.
- Add map clustering or category-aware decluttering at lower zoom levels.
- Add tests for content decoding, missing references and malformed URLs.
- Consider a shared schema validation script for both JSON content files.

## Build and platform notes
- Desktop JavaScript syntax was checked before editing; re-run after edits.
- The Python pipeline test suite has 17 tests and passed before editing.
- An iOS build/signing check requires Xcode on macOS and was not run in this environment.
- Verify the native player on a physical iPhone and simulator for playback, background audio, VoiceOver and sheet sizing.

## Bandcamp implementation notes
Use Bandcamp's official `https://bandcamp.com/EmbeddedPlayer/...` iframe. Do not scrape MP3 URLs or proxy audio. Playback is initiated by the user inside Bandcamp's player and depends on the release's public streaming settings and regional availability.
