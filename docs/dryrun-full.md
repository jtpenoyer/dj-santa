# Full dry run: the show as far as clips are recorded (Jeff t246u, Dec 11, 2026)

Until now the dry run (`helper/Start-DryRun.bat` → `helper/config.dryrun.json` → `helper/run-of-show.dryrun.json`) rehearsed only spots 1–3 plus stingers S-SH and S-FN. Jeff asked for it to run the full show as far as clips are recorded.

## What it covers now
In playlist order (starting on Somewhere in My Memory, slot 2):

| # | Item | Clip | Pinned break |
|---|---|---|---|
| 1 | S-SH Santa handoff (stinger) | `clips/final/santa-handoff.mp3` | Somewhere in My Memory → The Christmas Song (10.5 s before the end) |
| 2 | Spot 01 opener | `clips/final/spot-01-opener.mp3` | 90 s into The Christmas Song, skips to Faith Noel |
| 3 | S-FN stinger | `clips/final/stinger-faith-noel.mp3` | Faith Noel → Relient K We Wish You |
| 4 | Spot 02 | `clips/final/spot-02-santa-back.mp3` | Relient K We Wish You → Jingle Bell Rock (Helms) |
| 5 | S-RR stinger | `clips/final/stinger-run-run-rudolph.mp3` | Jingle Bell Rock (Helms) → Run Run Rudolph |
| 6 | Spot 03 split live board | lead-in `clips/final/spot-03-leadin.mp3` | Run Run Rudolph → Holly Jolly Christmas |
| 7 | Spot 06 | `clips/show/06-evergreen-rudolph.mp3` | Holly Jolly Christmas (Bublé) → Deck The Halls (Pentatonix); re-pinned Dec 16, 2026, so it comes before S-AP and spots 04/05 |
| 8 | S-AP stinger | `clips/final/stinger-afropiano.mp3` | Deck The Halls (Pentatonix) → AFROPIANO |
| 9 | Spot 04 | `clips/show/04-intro-door-code.mp3` | AFROPIANO → God Rest Ye |
| 10 | Spot 05 split live board | lead-in `clips/final/spot-05-leadin.mp3` | I Saw Three Ships → Deck the Halls (Mannheim) |
| 11 | S-AI stinger | `clips/final/stinger-all-i-want.mp3` | Deck the Halls (Mannheim) → All I Want (Bieber & Mariah) |
| 12 | Spot 07 split live board | lead-in `clips/final/spot-07-leadin.mp3` | All I Want (Bieber & Mariah) → Jingle Bells (Basshunter); re-pinned Dec 16, 2026 |
| 13 | Spot 08 | `clips/show/08-intro-memo.mp3` | Cascada Santa Clause Is Coming → Relient K 12 Days; re-pinned Dec 16, 2026 |
| 14 | Spot 09 split live board | lead-in `clips/final/spot-09-leadin.mp3` | NUTCRACKER MARCH → Sleigh Ride; re-pinned Dec 16, 2026, now before S-GR and the SN bit |
| 15 | S-GR stinger | `clips/final/stinger-grinch.mp3` | Sleigh Ride → You're A Mean One Mr. Grinch! |
| 16 | SN sequence (SN-A, hold, SN-B, skip) | `clips/final/sn-a.mp3`, `clips/final/sn-b.mp3` | Jeff t284u: SN-A starts 5.0 s before the Grinch ends, over the update bed; Silent Night is held at its start so SN-A's speech ends at SN + 2.0 s; the SN-B scratch onset cuts Silent Night at SN + 15.0 s (bed under SN-B); Next lands right after SN-B's last word; Nuttin' detected → SN-B and bed hard-cut |
| 17 | Spot 10 (Top Gun) | `clips/show/10-evergreen-maverick.mp3` | Nuttin' → It's The Most Wonderful Time; re-pinned Dec 16, 2026 (was Bieber Santa Claus → Feliz Navidad); or earlier, right before the 1st-bingo clip (spot 10 guarantee) |
| 18 | S-BS stinger | `clips/final/stinger-bieber-santa.mp3` | Thomas Rhett → Bieber Santa Claus Is Coming To Town |
| 19 | Spot 11 split live board | lead-in `clips/final/spot-11-leadin.mp3` | Bieber Santa Claus Is Coming To Town → Feliz Navidad; re-pinned Dec 17, 2026 (story map, Jeff t420u) |
| 20 | Spot 12 (flyby / Tinsel, stereo, take 3) | `clips/final/spot-12-pattern-full.mp3` | Feliz Navidad → Here Comes Santa Claus; re-pinned Dec 17, 2026, single pin (break C backup dropped) |
| 21 | Spot 13 split live board (take 2, FINAL) | lead-in `clips/final/spot-13-leadin.mp3` | Ben Rector Rudolph → Egzod's Carol of the Bells; re-pinned Dec 17, 2026 |
| 22 | Spot 14 split live board | lead-in `clips/final/spot-14-leadin.mp3` | Egzod's Carol of the Bells → Kelly Clarkson Underneath the Tree; re-pinned Dec 17, 2026 |
| 23 | S-JB stinger (any time after spot 14) | `clips/final/stinger-jingle-bell-rock.mp3` | Sugar Plum → Jingle Bell Rock (Deep House); pair rule loosened Dec 17, 2026 |

Runtime: about 1:35 from Go Live on Somewhere in My Memory (sim, Dec 11 night; it was about 1:08 when spot 11 was the last clip). In the sim: S-BS at 0:58:01, spot 10 1:01:37, spot 11 1:07:36, spot 12 1:13:21, spot 13 1:21:01, spot 14 1:31:46, S-JB 1:34:46, and the autopilot stops at 1:35:01 right after S-JB (during Dance of the Sugar Plum Fairy going into Jingle Bell Rock). The music keeps playing. A real run with Apple Music's gaps and the live boards takes a little longer.

Live boards 03, 05, 07, 09 and 11 keep their night behavior: lead-in, then the live middle from Supabase (`clb-dryrun-5`), or the stand-in `clips/evergreen-snowmen.mp3` if no live clip is ready, with the update bed. **Publish each live clip for its own slot shortly before that board.** The newest live clip wins, and playing a later slot's clip also marks the earlier live slots as done. In the sim, publishing 03, 05 and 07 all at the start made spot 03 play the spot 07 lead-in and skip boards 05 and 07.

## Starting mid-show: `DryRunStartTitle` / `DryRunStartArtist`
To rehearse from a later point, set the start song in `helper/config.dryrun.json`:
```json
"DryRunStartTitle": "Silent Night",
"DryRunStartArtist": "Cole"
```
- Both are case-insensitive substrings, matched against the title AND artist in `helper/track-durations.json`. Exactly one track must match. Leave both blank (`""`) to start from the top.
- At startup the helper logs `START SONG: slot N: ...`, then marks every item and stinger pinned before that song as done (one `skipped (pinned before the start song, slot N)` line each). Everything pinned at or after it fires as in a full run.
- Once Apple Music is playing, the helper presses Next until the start song is playing (at most `StartJumpMaxSkips`, 60). It never jumps back: if Apple Music is already past the start song, it starts from where it is.
- Spot 10 guarantee: if the start song is past spot 10's pin, spot 10 counts as already played.
- No match, or more than one, is an error: the helper logs `START SONG ERROR`, lists the closest matches (for example, `"Santa Claus"` alone matches four tracks: AFROPIANO, Cascada, Bieber, Here Comes Santa Claus), and exits with code 2 without starting the autopilot. Add the artist to fix it.
- Examples: `"Mean One"` / `"Music Now"` starts at the Grinch (slot 20): SN-A, SN-B, spot 09, spot 10, spot 11, done about 17½ min after Go Live. `"Silent Night"` / `"Cole"` starts at slot 21: about 15½ min.
- Set both back to `""` before a full rehearsal.

## What stops it
`stop_after_last_item: true` in the dry-run list. The helper stops once every item (the SN sequence included) has played and every listed stinger has played or its break has passed, so a stinger due after the last spot still fires. After S-JB (the last item in the list) it logs "Run of show complete" and stops. The overtime items OT1-OT4 are recorded (Dec 15) but are left out of the dry-run list on purpose (Dec 15 decision, option 1): overtime only makes sense while the final segment loops, and OT2-OT4 cannot fire once the playlist passes slot 35, so a dry run that included them would not stop. `tools/build_dryrun_list.py` skips them unless `"DryRunIncludeOvertime": true` is set in `helper/config.dryrun.json` (default false; not set). The night list keeps OT1-OT4 wired. Spot 14 and S-JB are a pair (Jeff t296u): S-JB plays only right after spot 14; if the dry run is started past spot 14's break the pair waits for a later pass and the dry run keeps running until both have played. Nothing plays a placeholder. Missing stinger placeholders (S-BS, S-JB, ...) are skipped and never stop the list.

## Keeping it current: `tools/build_dryrun_list.py`
```
python3 tools/build_dryrun_list.py          # regenerate helper/run-of-show.dryrun.json from helper/run-of-show.json
python3 tools/build_dryrun_list.py --check  # exit 1 if the dry-run list is out of date
```
- It walks the night list in order and keeps each item whose own clip exists: `file` for canned spots, `leadin` for live boards. A canned `fallback` stand-in does not count.
- It stops at the first item whose clip is missing. The SN item (`kind: "sn"`) counts as recorded only when both `sn_a` and `sn_b` exist.
- Missing stinger placeholders are skipped (listed in the `_comment`), never a stop.
- It keeps every stinger whose file exists and whose break comes before that first missing item.
- It copies items verbatim, so pinned breaks and the live-board keys stay the same as the night list. It sets `stop_after_last_item: true`.
- The EventKey stays in `config.dryrun.json` (`clb-dryrun-5`), so nothing here can play on Dec 18.
- After recording new clips (and wiring them in the night list), re-run the script and commit the regenerated list.

## Checks
- `pwsh -NoProfile -File tools/check_pins.ps1 -RunOfShow helper/run-of-show.dryrun.json`
- `pwsh -NoProfile -File tools/sim_full_dryrun.ps1` (no live clips: boards use the stand-in)
- `pwsh -NoProfile -File tools/sim_full_dryrun.ps1 -LiveSlots 03,05,07,09,11` (a live clip published before each board)
- `pwsh -NoProfile -File tools/sim_full_dryrun.ps1 -StartTitle "Mean One" -StartArtist "Music Now"` (start song; also `-StartTitle "Silent Night" -StartArtist Cole`)
- `pwsh -NoProfile -File tools/sim_full_dryrun.ps1 -BingoEarly` (1st bingo before spot 10: spot 10 plays ducked right before the bingo clip)
- `python3 -m unittest discover -s tools/tests` (includes the dry-run list builder tests)
- The older `tools/sim_dryrun.ps1` stops simulating after 28 min, so it no longer reaches the end of the dry run. It still checks spots 1–4 and the early stingers.

## For Jeff
```
cd <dj-santa folder>
git pull
helper\Start-DryRun.bat
```
Then play Apple Music from track 2, Somewhere in My Memory (John Williams). With a start song set, just press play; the helper skips ahead to it. `Start-DryRun.bat` always starts fresh (`-ResetState`), so no manual state reset is needed. Press Q in the helper window to quit.
