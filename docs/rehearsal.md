# Dress rehearsal of the live night, 1:1 (Jeff t367u / course correction, Dec 16, 2026)

Goal: a true 1:1 dress rehearsal with no surprises on Friday Dec 18. It runs the **actual** helper, helper/DJSanta.ps1, started with **helper\Start-DJSanta.bat**, in live mode, with real bingo cards, real leaderboard changes, real live-clip recording and publishing, and the box-side timer waking the agent for each live board scrape. The only difference is the config chosen at launch.

## Launch (Jeff's PC)

Start-DJSanta.bat already passes every argument through to DJSanta.ps1 (%*), and DJSanta.ps1 already accepts -ConfigPath. **No helper code change is needed.**

| | Command (in helper\) |
| --- | --- |
| Night (Friday) | Start-DJSanta.bat -Live |
| Rehearsal, option A (separate key) | Start-DJSanta.bat -Live -ConfigPath config.rehearsal.json |
| Rehearsal, option B (real night key) | Start-DJSanta.bat -Live (identical to Friday) |

-Live is needed because helper/config.json has "DryRun": true today (the docs say to set it false or pass -Live on the night). Whatever Jeff does on Friday, do the same at the rehearsal.

helper/config.rehearsal.json is a byte-for-byte copy of helper/config.json except "EventKey": "clb-rehearsal-1":

    3c3
    <   "EventKey": "clb-2026-12-18",
    >   "EventKey": "clb-rehearsal-1",

It runs the night run of show (run-of-show.json, the default). The helper prints the config file it loaded (CONFIG: config.rehearsal.json) and writes it in the go_live telemetry row, so the log proves which config ran. If main's config.json changes before the rehearsal (the other change set landing now), regenerate the rehearsal config as a copy of the new config.json with only the EventKey changed.

The earlier Start-Rehearsal.bat was removed: the rehearsal uses Start-DJSanta.bat.

## Agent side (box), same as the night

    cd /workspace/dj-santa
    python3 tools/live_update.py events --event-key <rehearsal key>
    python3 tools/live_update.py wait-until --event-key <rehearsal key> --ros helper/run-of-show.json --pin-slot 03 \
        --fallback-go-live <GO LIVE HH:MM:SS> --fallback-offset 11:00 \
        --then-prepare --run rehearsal-1 --slot 03 --event-name "<rehearsal bingo event>" --fresh
    # one eleven_v4 generation (Tyler Cruz SA7eD52NRr8WAehitVt1, generations_count 1), then:
    python3 tools/live_update.py publish --run rehearsal-1 --slot 03 --event-key <rehearsal key> --url '<master_url>'

The timer is the box-side wait-until, anchored on helper telemetry and the slot's pinned break (about 200 s before the slot fires), the method used since dry run 3 (docs/dryrun-2.md). Repeat per live slot 03, 05, 07, 09, 11, 13, 14 (OT2/OT4 in overtime). Bingo calls: bingo-text, publish 1st/2nd as --slot next, 3rd as slot 15 with --final (tools/bingo_templates.json). Always pass --event-key explicitly: publish_live_clip.py defaults to the night key.

## Differences from the night

| Item | Option A: separate key clb-rehearsal-1 | Option B: real night key clb-2026-12-18 |
| --- | --- | --- |
| Launch | one extra argument, -ConfigPath config.rehearsal.json | identical to Friday |
| Helper EventKey | different string; only used to filter live rows, name the state file and tag telemetry. Same code path. | identical |
| Live clips / Supabase rows | under clb-rehearsal-1; invisible to the night helper | under the night key; rows older than LiveMaxAgeMinutes (25) are never played, but the status line "live ready N" counts every verified unplayed row regardless of age, so leftovers would show up on Friday |
| manifest.json (fallback list) | publishing sets top-level event_key to the rehearsal key; the night helper ignores its final flag when the keys differ | a rehearsal 3rd-bingo --final leaves top-level final: true; must be reset before Friday |
| PC saved progress helper\cache\state-<EventKey>.json | separate file | same file as Friday; ignored if older than ResumeStateMaxAgeHours (6), or if the finale finished, but delete it to be safe |
| Telemetry dj_helper_events | separate key | mixed with Friday's rows; the wake logic uses the latest go_live, so old rows only matter if the rehearsal were within the same session |

Bingo cards and leaderboard (independent of A/B):
- **Separate rehearsal bingo event** (e.g. "2026 Penoyer Rehearsal Christmas Lights"): real cards, real marking, real locks. Difference: the event name passed to prepare --event-name and the leaderboard URL (leaderboard.html?event=...). The official event stays untouched. Cleanup: optional organizer wipe of the rehearsal event only.
- **Official event "2026 Penoyer Family Christmas Lights"**: fully identical, including the event name. Needs the official cards generated before the rehearsal, and afterwards every card reset (organizer reset per card, or regenerate the same cards, which wipes and re-registers that event). Risky if cards were already handed out.
- **Official event in test mode (qtest=1, &test=1)**: not identical (test banner, dummy questions) and tools/live_update.py prepare reads only test=false, so it would need a code change. Not recommended.
- As of Dec 16 the board view is empty: no cards are registered for any event yet.

## Purge afterwards

    python3 tools/purge_live.py --event-key clb-rehearsal-1                        # show only
    python3 tools/purge_live.py --event-key clb-rehearsal-1 --apply --commit       # option A
    python3 tools/purge_live.py --event-key clb-2026-12-18 --purge-night-key-after-rehearsal --apply --commit   # option B only

- The night key is refused unless --purge-night-key-after-rehearsal is given, and that flag is refused with any other key. Never run a night-key purge on Dec 18.
- Git: removes live/<key>/ and that key's manifest entries; resets the top-level manifest key to the night key (option A) and final to false. --push pushes to main only with Jeff's OK.
- Supabase: the anon key has SELECT and INSERT only on dj_live_clips and dj_helper_events, so the script lists the rows and prints the DELETE statements. Deleting them needs the Supabase dashboard SQL editor or an admin connector. Required for option B (otherwise "live ready N" on Friday); optional for option A.
- PC: delete helper\cache\state-<key>.json (option B especially) and, if wanted, helper\cache\live\<key>\.
- Before Friday: confirm dj_live_clips has no rows for clb-2026-12-18 (empty on Dec 16) and manifest.json has final: false.

## Credits (estimate_only, Dec 16, eleven_v4, Tyler Cruz, 1 generation)

Typical A3 update (179 chars) 89.5 credits; 1st-bingo prefix (78 chars) 39. Full rehearsal like the night: about 750-850 credits, plus about 180 for OT2/OT4.
