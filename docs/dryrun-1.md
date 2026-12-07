# Dry run 1: spots 1–3 with a real live update (runbook)

Rehearsal of the night's first three spots, run exactly like the night: Jeff starts the helper, plays Apple Music from **track 2** (John Williams: Somewhere in My Memory), sends one chat message, **"Go Live"**, and touches nothing else. The agent schedules one wake at **Go Live + 7:00** (rounded down to the minute) to make the spot 3 live update and push it to GitHub, and records a wake-to-GitHub benchmark.

EventKey **clb-dryrun-1**: nothing from this run can play on Dec 18 (the night's helper only plays `clb-2026-12-18`). The night files (`helper/run-of-show.json`, `helper/config.json`) are unchanged.

## Jeff (Windows PC)

1. In the `dj-santa` folder: `git pull` (gets the helper, `Start-DryRun.bat`, the dry-run config and run of show, the three clips and the update bed). If git refuses because of local edits: `git stash`, then `git pull`.
2. Double-click `helper\Start-DryRun.bat`. It already passes `-ExecutionPolicy Bypass`, `-Live` and `-ResetState`. Files that come from `git pull` are not marked as downloaded, so no Unblock is needed. Only if Windows still blocks it: `powershell -ExecutionPolicy Bypass -Command "Unblock-File -Path .\helper\*"`.
3. Start it no more than about 5 minutes before Go Live (it reads GitHub every 20 s; see Risks). The banner should say `MODE: LIVE`, `EVENT KEY: clb-dryrun-1`, `SHOW: Dry run 1 …`, and the log should say `Spot 01 waits for 'The Christmas Song' by 'Nat King Cole'`.
4. In Chrome / Apple Music, play the playlist from track 2, then send "Go Live" in chat.
5. Discord, if used: share the entire screen with sound (the bed and the voice come from the helper, not from Chrome).
6. After spot 3 the helper logs `Run of show complete … Autopilot stopping; the music keeps playing.` and closes; the music keeps going. The log is `helper\logs\autopilot-<time>.log`.

## Expected fire times (relative to Go Live = play pressed on track 2)

Deterministic result of the night cadence (`SongsBetweenSpots` 2, `MinGapMinutes` 5, `MaxGapMinutes` 10, spots at song boundaries), with Jeff's screenshot song lengths, the real clip lengths, and a 0.6 s Next latency (`tools/sim_dryrun.ps1`). Add about 1 s if John Williams is the 1:04 catalog cut.

| Time | What happens |
|---|---|
| +0:00 | John Williams (pre-show). Logged "not the opener". No spot. |
| **+1:03** | **Spot 1** fires on Nat King Cole: The Christmas Song (title + artist match). Duck to 40 % over 0.7 s; voice from about +1:04.4 (55.69 s clip). |
| +1:36.7 | Mid-clip Next at clip 32.29 s; Faith Noel starts about +1:37.3 (Cole plays about 34 s). |
| +2:00.1 | Spot 1 ends; music back to 100 % instantly (the clip ends just before Faith Noel's 0:23 hit). |
| +6:09 | Relient K starts (2 songs since spot 1 but only 4:09 gap; no spot). |
| **+7:00** | **Agent wake** (rounded down to the minute). |
| **+8:21.8** | **Spot 2** (rule-two door) ducked over Bobby Helms: Jingle Bell Rock. 17.35 s clip; ends about +8:42.5. |
| +10:31 / +12:58 | Run Run Rudolph, Holly Jolly Christmas (gap 4:16 at Bublé; no spot). |
| **+15:00.0** | **Spot 3** at the start of Pentatonix: Deck The Halls. Pause at +15:00.4, bed on +15:00.7, lead-in +15:01.2 to +15:08.9, live clip right after (about 11 s), bed off and resume about +15:20. |

Alternate (26–27 % in the old randomized sims): spot 2 on Relient K (+6:09) and spot 3 on Bublé (about +12:58). On this run it would only happen if the real song lengths differ from the screenshot; it still leaves the wake about 4.5 minutes of margin.

## Wake procedure (agent, at Go Live + 7:00)

Zero tolerance for extra credits: exactly one TTS call (about 128 credits for the current board, inside the approved ~150). Run everything from `/workspace/dj-santa`.

1. First thing on waking (starts the benchmark clock, reads the board, builds the text):

       python3 tools/live_update.py prepare --run dryrun-1 --slot 03 --event-key clb-dryrun-1 --fresh

   It prints the exact live text, its billed length, and the exact MCP call. With the board as of Dec 6, 11:02 PM MST (Team Jingle Jammers needs 1, The Penoyers 6, Team Sleigh Bells 8; none locked) it picks A1-6:
   `Last I checked, Team Jingle Jammers is one square from bingo! All three spots still up for grabs. No celebrating YET! Jingle UP!` (128 characters; lead-in + live = 214, under 220, so the outro stays).

2. `python3 tools/live_update.py mark --run dryrun-1 --step "TTS requested"`

3. One ElevenLabs MCP call, never retried (a retry bills again):

       CallDynamicTool namespace "user-Elevenlabs", toolName "creative_generate_speech",
       arguments {"prompt": "<exact LIVE TEXT from step 1>", "model_id": "eleven_multilingual_v2",
                  "voice_id": "SA7eD52NRr8WAehitVt1", "generations_count": 1}

   `generations_count` must be 1 (the tool defaults to 2). The tool takes no stability/similarity settings; flow defaults apply, as for every take so far.

4. Poll `creative_get_flow_run_status` with the returned `flow_id` and `session_ids` until `all_completed` (or `has_failures`). Take the audio URL (`master_url` in the media; or `creative_get_generations` → `full_res_url`). Then:

       python3 tools/live_update.py mark --run dryrun-1 --step "TTS returned"
       python3 tools/live_update.py publish --run dryrun-1 --slot 03 --event-key clb-dryrun-1 --url '<audio url>'

   (Or download it yourself and pass `--mp3 /workspace/dj-santa-work/live/dryrun-1/03-tts.mp3`.) Publish levels it (dry: highpass 70 + two-pass loudnorm −16 LUFS, TP −1.8, mono 44.1 kHz 192k; the lead-in measures −16.4 LUFS / −1.9 dBTP), runs `tools/publish_live_clip.py <leveled> --slot 03 --event-key clb-dryrun-1 --text <text>` (commits only the clip + manifest.json and pushes), polls GitHub (API via `gh`, and raw) until both serve it, and prints the totals.

5. Benchmark log: `docs/benchmarks/dryrun-1.log` (wake, board read, text ready, TTS requested, TTS returned, TTS downloaded, mixed, push done, visible on GitHub (api), visible on GitHub (raw), totals). `python3 tools/live_update.py totals --run dryrun-1` reprints them. The helper's own log adds `LIVE CLIP FIRST SEEN … publish->seen N s` and `LIVE CLIP PLAYING …` for the PC side.

**If anything stalls:** the clip must be visible on GitHub by about +14:30. If it is not, stop; do not publish late (the helper ignores a slot 03 clip once spot 3 has played). The helper plays the lead-in + stand-in at spot 3 instead. Do not touch `clb-2026-12-18` entries and do not use `--prune-other-events`.

## Stand-in

No purpose-written stand-in exists. The dry run uses `clips/evergreen-snowmen.mp3` (Tyler Cruz, 11.1 s, −16.3 LUFS, no team names or standings): "Elf King traffic report: the workshop says the roads look lit. Thanks, Gary, very helpful. Watch out for inflatable snowmen, they're sneaky, and stay sharp on those cards!" It follows "Fake NEWS!" acceptably but is not a standings line. A generic "board's still loading" stand-in would need a new recording (not made; no credits). Remove `"standin"` from the item to get the lead-in alone. `leaderboard-example.mp3` was rejected because it names made-up teams.

## Simulation (box)

`pwsh -NoProfile -File tools/sim_dryrun.ps1 -Scenario live|missing|nostandin|late|stale` runs the real helper functions on a fake clock with the real run of show and clip lengths and a local fake live clip (`clips/raw/spot-03-live-SAMPLE.mp3`; nothing on GitHub). All five pass with zero bed/music overlaps.
