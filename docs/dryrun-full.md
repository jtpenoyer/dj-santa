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
| 7 | S-AP stinger | `clips/final/stinger-afropiano.mp3` | Deck The Halls (Pentatonix) → AFROPIANO |
| 8 | Spot 04 | `clips/show/04-intro-door-code.mp3` | AFROPIANO → God Rest Ye |
| 9 | Spot 05 split live board | lead-in `clips/final/spot-05-leadin.mp3` | I Saw Three Ships → Deck the Halls (Mannheim) |
| 10 | S-AI stinger | `clips/final/stinger-all-i-want.mp3` | Deck the Halls (Mannheim) → All I Want (Bieber & Mariah) |
| 11 | Spot 06 | `clips/show/06-evergreen-rudolph.mp3` | All I Want → Jingle Bells (Basshunter) |
| 12 | Spot 07 split live board | lead-in `clips/final/spot-07-leadin.mp3` | Cascada Santa Clause Is Coming → Relient K 12 Days |

Runtime: about 43 min from Go Live on Somewhere in My Memory. Spot 07's board ends about 42:48, and the autopilot stops right after it. The music keeps playing.

Live boards 03, 05 and 07 keep their night behavior: lead-in, then the live middle from Supabase (`clb-dryrun-5`), or the stand-in `clips/evergreen-snowmen.mp3` if no live clip is ready, with the update bed. **Publish each live clip for its own slot shortly before that board.** The newest live clip wins, and playing a later slot's clip also marks the earlier live slots as done. In the sim, publishing 03, 05 and 07 all at the start made spot 03 play the spot 07 lead-in and skip boards 05 and 07.

## What stops it
`stop_after_last_item: true` in the dry-run list. After spot 07 the helper logs "Run of show complete" and stops. Spot 08 (`clips/show/08-intro-memo.mp3`) is the first item with no recording, so it and everything after it are left out. Nothing plays a placeholder.

## Keeping it current: `tools/build_dryrun_list.py`
```
python3 tools/build_dryrun_list.py          # regenerate helper/run-of-show.dryrun.json from helper/run-of-show.json
python3 tools/build_dryrun_list.py --check  # exit 1 if the dry-run list is out of date
```
- It walks the night list in order and keeps each item whose own clip exists: `file` for canned spots, `leadin` for live boards. A canned `fallback` stand-in does not count.
- It stops at the first item whose clip is missing.
- It keeps every stinger whose file exists and whose break comes before that first missing item.
- It copies items verbatim, so pinned breaks and the live-board keys stay the same as the night list. It sets `stop_after_last_item: true`.
- The EventKey stays in `config.dryrun.json` (`clb-dryrun-5`), so nothing here can play on Dec 18.
- After recording new clips (and wiring them in the night list), re-run the script and commit the regenerated list.

## Checks
- `pwsh -NoProfile -File tools/check_pins.ps1 -RunOfShow helper/run-of-show.dryrun.json`
- `pwsh -NoProfile -File tools/sim_full_dryrun.ps1` (no live clips: boards use the stand-in)
- `pwsh -NoProfile -File tools/sim_full_dryrun.ps1 -LiveSlots 03,05,07` (a live clip published before each board)
- The older `tools/sim_dryrun.ps1` stops simulating after 28 min, so it no longer reaches the end of the dry run. It still checks spots 1–4 and the early stingers.

## For Jeff
```
cd <dj-santa folder>
git pull
helper\Start-DryRun.bat
```
Then play Apple Music from track 2, Somewhere in My Memory (John Williams). `Start-DryRun.bat` always starts fresh (`-ResetState`), so no manual state reset is needed. Press Q in the helper window to quit.
