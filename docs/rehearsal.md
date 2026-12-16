# Dress rehearsal of the live night (Jeff t367u, prepared Dec 16, 2026)

Goal: run the helper, the bingo cards, the leaderboard, the agent's timed board scrapes and the live recordings exactly as on Friday Dec 18, then purge the rehearsal's live clips. Nothing here touches the night key `clb-2026-12-18` or the official bingo event "2026 Penoyer Family Christmas Lights".

## Keys and events

| | Night | Rehearsal |
| --- | --- | --- |
| Helper config | `helper/config.json` (`Start-DJSanta.bat -Live`) | `helper/config.rehearsal.json` (`Start-Rehearsal.bat`) |
| Helper EventKey | `clb-2026-12-18` | `clb-rehearsal-1` |
| Run of show | `helper/run-of-show.json` | same night list |
| Live clips | `live/clb-2026-12-18/`, `dj_live_clips.event_key = clb-2026-12-18` | `live/clb-rehearsal-1/`, rows with `clb-rehearsal-1` |
| Bingo event | `2026 Penoyer Family Christmas Lights` (test=false) | **separate event**, e.g. `2026 Penoyer Rehearsal Christmas Lights` (proposal), cards opened normally (not test mode) |
| Leaderboard | `leaderboard.html` | `leaderboard.html?event=2026%20Penoyer%20Rehearsal%20Christmas%20Lights` |

Why a separate bingo event and not `&test=1` on the official one: `tools/live_update.py prepare` reads `board` with `event=eq.<name>` and `test=eq.false`, so test-mode rows are invisible to it without a code change. A separate event keeps the official event's cards untouched, including the generator rule that regenerating an event wipes all its cards. As of Dec 16, 2026 the `board` view is empty (no cards registered for any event yet).

Isolation: the helper only plays live clips whose `event_key` equals its own `EventKey` (`Test-LiveEntryShape` in `helper/DJSanta.ps1`), and the top-level manifest `final` flag is ignored when the manifest's `event_key` differs. Rehearsal rows and files can therefore never play on the night, even before the purge.

## Before the rehearsal

1. Merge/rebase this branch onto the finished night code (the t349u-t366u changes: missed-update stand-ins, crowbar pair after an early 3rd bingo, finale crossfades, v4 live text) and push the result to `main`, because the PC pulls `main` and the published raw URLs point at `main`.
2. Jeff generates the rehearsal cards in the bingo generator under the rehearsal event name (his organizer password), e.g. 3-5 teams, and shares the card links. Do **not** add `qtest=1` to the links.
3. PC: `git pull`, then `helper\Start-Rehearsal.bat`. Jeff's laptop as on the night (ethernet, Discord screen share with sound, Apple Music playlist from track 2). Jeff sends **Go Live** in chat.

## During the rehearsal (agent, box)

Same loop as the night, with the rehearsal key and event on every command:

```bash
cd /workspace/dj-santa
python3 tools/live_update.py events --event-key clb-rehearsal-1
python3 tools/live_update.py wait-until --event-key clb-rehearsal-1 --ros helper/run-of-show.json --pin-slot 03 \
    --fallback-go-live <GO LIVE HH:MM:SS> --fallback-offset 11:00 \
    --then-prepare --run rehearsal-1 --slot 03 --event-name "2026 Penoyer Rehearsal Christmas Lights" --fresh
# one eleven_v4 generation (Tyler Cruz SA7eD52NRr8WAehitVt1, generations_count 1), then:
python3 tools/live_update.py publish --run rehearsal-1 --slot 03 --event-key clb-rehearsal-1 --url '<master_url>'
```

Repeat for slots 05, 07, 09, 11, 13, 14 (and OT2/OT4 if overtime). `prepare` and `wait-until` both take `--event-name`; every publish must pass `--event-key clb-rehearsal-1` (`publish_live_clip.py` defaults to the NIGHT key if it is omitted). Bingos: the board rows show `locked` with `lock_ms`; use `bingo-text` and publish 1st/2nd as `--slot next`, 3rd as slot 15 `--final` (`tools/bingo_templates.json`, night_of). To rehearse the missed-update path, deliberately skip publishing one slot and confirm the lead-in + rotating stand-in plays.

Cadence: box-side `wait-until` per live slot, anchored on the helper telemetry (`dj_helper_events`) and the slot's pinned break, waking about 200 s before the slot fires (pipeline 160 s + margin 40 s). This is the method chosen after a scheduler wake fired 9.5 min late in dry run 3 (`docs/dryrun-2.md`). The agent must be awake at each wake because the TTS call goes through the ElevenLabs connector.

## Purge afterwards

```bash
python3 tools/purge_live.py --event-key clb-rehearsal-1                 # show only
python3 tools/purge_live.py --event-key clb-rehearsal-1 --apply --commit # remove live/clb-rehearsal-1/ + its manifest entries
python3 tools/purge_live.py --event-key clb-rehearsal-1 --push          # push to main, only with Jeff's OK
```

- The script refuses `clb-2026-12-18` and accepts only `clb-rehearsal-N`, `clb-dryrun-N` or `desk-test`.
- Supabase: the anon key can only SELECT and INSERT `dj_live_clips` / `dj_helper_events`, so the script lists the rehearsal rows and prints the DELETE statements. Deleting them needs the Supabase dashboard SQL editor (or an admin connector). They are harmless if left, because the night helper only reads `clb-2026-12-18` rows.
- Bingo: rehearsal cards live in the rehearsal bingo event; remove them with the organizer's wipe for that event only, if wanted. Never wipe the official event.
- Before Friday, check `dj_live_clips` for `clb-2026-12-18` is empty.

## Credits (estimate_only, Dec 16, 2026, eleven_v4, Tyler Cruz, 1 generation)

- Typical A3 live update (179 characters): **89.5 credits**.
- 1st-bingo prefix (78 characters): **39 credits**.
- A full rehearsal like the night: 7 live boards (03-14) about 630, plus 3 bingo calls about 120-200, about **750-850 credits**; add about 180 for OT2/OT4.
