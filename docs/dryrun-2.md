# Dry run 2 and 3 (spots 1–3, Supabase live clips, early starts, telemetry)

All times are America/Denver (MST). Built December 6–7, 2026 after dry run 1. Zero ElevenLabs credits were spent building or testing this.

## Dry run 5 (split-board pause fix + mid-spot session adoption; EventKey `clb-dryrun-5`)

Built Dec 7, 2026 (America/Denver) from Jeff's dry-run-4 notes (t192u: "Holly Jolly Christmas started beneath spot 3 before the pause. The audio didn't duck to zero as anticipated"). Zero ElevenLabs credits.

**A) Split-board pause.** In dry run 4 spot 3 (`SplitPauseAt` `later`) the music faded to silence ending at max(song end, lead-in end) = the lead-in end, about 3 s after Run Run Rudolph ended, so Holly Jolly Christmas played at the held 40% under the lead-in until then. New default **`before`**: the music fades to 0 (about 500 ms, `PauseFadeLeadMs`) so it is silent `SplitSilenceLeadSeconds` (0.3 s) **before** the predicted song end from the duration table; the player is paused at the predicted song end; the lead-in keeps playing; the next song is never audible before the live middle/stand-in ends and the music resumes (fade-in as before). If the song ends earlier than predicted and the track change is detected, the music is muted and paused at once. `songend` and `later` stay available with their old behavior.

Sim (`tools/sim_dryrun.ps1 -Scenario missing -PS51Json`, audible new-song audio before the pause, volume-weighted seconds):

| SplitPauseAt | detect lag 0.6 s (default) | detect lag 0 | songs 1.5 s shorter than table |
|---|---|---|---|
| `later` (dry run 4) | 1.46 | | 2.06 |
| `songend` | 0.22 | | 0.34 |
| **`before` (new default)** | **0.10** | **0.00** | 0.34 |

The remaining 0.10 s with the default 0.6 s detection lag comes from the helper's track clock starting late (the media session shows the new title late), so the predicted end is late too. The knob `SplitSilenceLeadSeconds` was raised to **0.8** after dry run 5 (Jeff OK'd clipping song endings about half a second more); at 0.8 the sim gives 0.00 s leak with the default detect lag.

**B) Mid-spot audio session adoption.** During every spot/stinger the helper re-lists the render sessions right after a detected track change and about every 1 s while it runs. A newly Active browser/music session that is not held yet is adopted: its own original volume is recorded, it is set to original x current duck level (0 if the split board is already in its faded/paused phase) and it joins the held set, so it is restored at spot end. The helper's own pid is skipped; only browser/music sessions are candidates, so another app on another device is not adopted, while a browser session on another device is. Logged as `new music session held mid-spot (...)` (console + telemetry heartbeat). A session inventory is logged at startup: `Audio sessions at startup (default output '...')`. Sim: `-NewSession` (a new Chrome session opens mid spot 2 and is adopted at 0.40), `-NewSessionOtherDevice` (a Discord session on another device is not adopted).

**C) Update bed on split live-update boards (Jeff t193u, t194u).** Only split live-update boards (spot + live update: 3, 5, 7, 9, 11, 13, 14, OT2, OT4) use the update bed. Regular spots and stingers play over the playlist with no bed; beds baked into their own files (such as the spot 2 jiggle) are unchanged. On an early-start split board the bed now starts **under the lead-in at the spot's early start**, while the outgoing song plays ducked (before: it started only after the music paused; dry run 3 log: bed on at 19:47:25.886). There is no bed-lead wait before the lead-in, so the pinned early start is not pushed late; the bed fades in over 450 ms under the lead-in. It runs continuously through the lead-in, the pause gap and the live middle / stand-in. At the end the music resumes at 0 and fades in over `PauseFadeInMs` (900 ms) while the bed fades out over the same 900 ms (**crossfade**), instead of stopping the bed and then fading the music in. Bed level unchanged (-22 dB), dry, volume and fades only. Sim (`-Scenario missing`): bed player starts at the spot 3 early start (+14:28.6, same moment as the lead-in voice, music at 0.40), stays on through the pause and the stand-in, music resumes with the bed still running, bed stops 1.0 s later at volume 0; no violations.

**Go Live worker: zero-credit live-update test (Jeff t196u, approved).** At the real spot-3 wake, publish the EXISTING dry run 2 live clip `live/clb-dryrun-2/03-20261207T072553Z.mp3` as `clb-dryrun-5` slot 03 through the normal publish path (new unique name `live/clb-dryrun-5/03-<stamp>.mp3` on GitHub + `dj_live_clips` row, anon key). No TTS. `publish --from-file` copies the finished clip byte-for-byte (no re-leveling, so the sha256 stays `242560f06334a420b67e26475c0d31eeae09739e4a1b8d0a608c397223bfa7f7`); `--dry-run` prints the planned path and sha256 without git or Supabase.

```bash
cd /workspace/dj-santa
# 1. at Go Live, in the background:
python3 tools/live_update.py wait-until --pin-slot 03 --event-key clb-dryrun-5 --run dryrun-5 \
    --fallback-go-live <GO LIVE HH:MM:SS> --fallback-offset 11:00 --then-prepare --slot 03 --fresh
# 2. at the wake (prints WAKE target=...; prepare runs right away: board read + text for the record)
# 3. immediately, no TTS:
python3 tools/live_update.py publish --run dryrun-5 --slot 03 --event-key clb-dryrun-5 \
    --from-file live/clb-dryrun-2/03-20261207T072553Z.mp3
# 4. timestamps are marked by publish itself (push done, visible on GitHub (raw), supabase row, visible to helper (supabase));
#    extra notes: python3 tools/live_update.py mark --run dryrun-5 --step "<step>" --note "<text>"
# dry check beforehand (no row, no push):
python3 tools/live_update.py publish --run dryrun-5-drycheck --slot 03 --event-key clb-dryrun-5 \
    --from-file live/clb-dryrun-2/03-20261207T072553Z.mp3 --dry-run
```

**Jeff's steps (PC) for dry run 5:** `git pull`, press Q on any running helper, double-click `helper/Start-DryRun.bat` (EventKey `clb-dryrun-5`), check the startup lines `Audio sessions at startup ...` and the spot 3 line `split early: ... music fades to silence 0.3s before the predicted song end, then pauses at the song end`, start Apple Music on John Williams, send Go Live, and after the run send the helper log and say whether any music was heard under the spot 3 lead-in after Run Run Rudolph ended. The box agent uses `--event-key clb-dryrun-5 --run dryrun-5` and makes no TTS call without a credit OK.

## Dry run 5 results (Go Live 21:40:38 MST, Dec 7, 2026; EventKey `clb-dryrun-5`)

Zero ElevenLabs credits: at the spot-3 wake the existing dry run 2 live clip `live/clb-dryrun-2/03-20261207T072553Z.mp3` was published byte-for-byte with `publish --from-file` (`eec23b0`) as `live/clb-dryrun-5/03-20261208T045143Z.mp3` (commit `cccb585`, same sha256 `242560f0...`).

**Benchmark (live-update pipeline, docs/benchmarks/dryrun-5.log):**

| Step | MST | Since wake |
|---|---|---|
| Wake (target 21:51:35.593, drift +0.284 s late) | 21:51:35.876 | 0.0 s |
| Board read / text ready | 21:51:36.027 | 0.2 s |
| Existing clip selected (publish started) | 21:51:42.903 | 7.0 s |
| Push done (`cccb585`) | 21:51:45.136 | 9.3 s |
| Visible on GitHub raw | 21:51:45.262 | 9.4 s |
| Supabase row (dj_live_clips id 11) | 21:51:45.469 | 9.6 s |
| Visible to helper (anon select) | 21:51:45.840 | 10.0 s |
| Seen by PC (`CLIP_SEEN` via supabase, publish -> seen 17 s) | 21:52:02.578 | 26.7 s |
| Played (`CLIP_PLAYED`, at the spot 3 board start) | 21:54:57.080 | 201.2 s |

The 6.9 s between text ready and the publish start is the agent's reaction time after the worker woke (0 credits used).

**Spots (telemetry `dj_helper_events`):**

| Spot | Fired (MST) | Offset | Clip detail (`spot_end`) |
|---|---|---|---|
| Spot 1 (opener marker, Cole) | 21:42:58.706 | 90.2 s into The Christmas Song (target 90 s) | `spot-01-opener.mp3 pos=55.72/55.72s peak=0.809 audible=True` |
| Spot 2 (early start, Relient K -> Jingle Bell Rock) | 21:50:16.768 | **5.73 s before the estimated end** 21:50:22.500 (6.85 s before the detected Jingle Bell Rock start 21:50:23.617) | `spot-02-santa-back.mp3 pos=17.37/17.37s peak=0.793 audible=True` |
| Spot 3 (split board, Run Run Rudolph -> Holly Jolly Christmas) | 21:54:57.058 | **5.71 s before the estimated end** 21:55:02.765 | lead-in `pos=7.71/7.71s peak=0.798`, live `03-20261208T045143Z.mp3 pos=8.65/8.65s peak=0.789`, both `audible=True` |

**Spot 3 detail from telemetry:** the lead-in ran ~21:55:00 to ~21:55:07.7 and the live clip ~21:55:07.7 to ~21:55:16.4; the spot ended 21:55:17.762 and the helper exited. The 21:55:01.012 heartbeat (lead-in +1 s) shows Chrome held at 0.4 (ducked). The 21:55:03.895 heartbeat "audio 1s after track change Holly Jolly Christmas" shows Chrome held at **0**, peak 0, so the music was silent about 1 s after Holly Jolly was detected; at 21:55:08.730 (live clip +1 s) Chrome was still at 0. The held set was only Chrome pid 25328 the whole spot, and no `new music session held mid-spot` row was logged, so no new mid-spot session appeared. The split-pause, update-bed and crossfade lines are written only to the PC helper log, not to telemetry, so the exact silence time, the bed start and the 900 ms crossfade cannot be confirmed from the box.

**Follow-up:** `SplitSilenceLeadSeconds` raised from 0.3 to 0.8 (helper default, `config.json`, `config.dryrun.json`; Jeff OK'd clipping song endings about half a second more). Sim (`-PS51Json`, detect lag 0.6 s): `before` 0.10 s leak at 0.3 -> **0.00 s** at 0.8, in both the live-clip and stand-in scenarios; bed/music overlap violations 0. With songs 1.5 s shorter than the table the leak stays 0.28 s at 0.8: there the song change is detected before the planned silence point, and the mute follows detection (0.7 s later), so the planned lead does not apply.

## Dry run 4 results (Go Live 21:05:23 MST, Dec 7, 2026; EventKey `clb-dryrun-4`)

**All three spots were audible**, confirmed by Jeff and by the new per-clip measurements (helper's own audio-session peak):

| Spot | Fired (MST) | Target | Offset | Clip detail (`spot_end`) |
|---|---|---|---|---|
| Spot 1 (opener marker, 90 s into Cole) | 21:07:50.997 | 21:07:50.92 | +0.08 s | `pos=55.72/55.72s peak=0.809 audible=True` |
| Spot 2 (early start, Relient K -> Jingle Bell Rock) | 21:15:07.282 | song end 21:15:13.013 - 5.9 s | +0.17 s = **5.73 s before the end** | `spot-02-santa-back.mp3 pos=17.37/17.37s peak=0.793 audible=True` |
| Spot 3 (split board, Run Run Rudolph -> Holly Jolly Christmas) | 21:19:47.964 | song end 21:19:53.709 - 5.9 s | +0.16 s = **5.75 s before the end** | lead-in `pos=7.71/7.71s peak=0.801`, stand-in `pos=11.15/11.15s peak=0.818`, both `audible=True` |

- **Spot 2 peak 0.793**, Jeff heard it. The helper's own session and Chrome were both on `Headphones (Realtek(R) Audio)`, the helper session at volume 1, not muted; Chrome was held at 0.4, also 1 s after the song change.
- **Wake:** 21:16:26.883, **1.08 s early** versus 200 s before spot 3's fire. Anchor history: John Williams -> Cole (cut estimate, 6.5 s earlier) -> Faith Noel -> We Wish You a Merry Christmas -> Jingle Bell Rock. No `sync_error`.
- **Start order** (Jeff t191u: helper first in dry run 3, music first in dry run 4): ruled out by the code. Nothing holds or caches an audio session at startup; `Hold` re-lists all render sessions at each spot, and the held flag is cleared when the spot restores the volume.
- **Split-pause bug (t192u):** Holly Jolly Christmas started under the spot 3 lead-in at 40% before the pause, because `SplitPauseAt` `later` waited for the lead-in end. Fixed in dry run 5 (`before`, see above).

## Dry run 4 (spot 2 was silent in dry run 3; EventKey `clb-dryrun-4`)

Dec 7, 2026 (America/Denver). Jeff heard spot 1 and spot 3 but **nothing at spot 2**. Zero ElevenLabs credits; same clips, same pins, only diagnostics and a guard change. Dry-run-3 rows and files are left alone.

**What the dry run 3 telemetry shows for spot 2** (`spot-02-santa-back.mp3`): `spot_start` 19:42:34.763 (early start, 5.8 s before the song end, duck mode), `spot_end` 19:42:56.546, `played=True`. That is 21.78 s for a 17.35 s clip plus lead and restore, so the helper's player position advanced through the whole clip (a stalled player would have hit the hard stop and taken 24 s or more). The file is tracked (commit cd33005), 416,957 bytes, the same format as spots 1 and 3, with audio all the way through. The music kept playing afterwards (no pause fallback). **The helper never measured sound, only the player position, so `played=True` could be logged for a clip nobody heard.** The root cause is not proven from this evidence. Hypotheses, in order:

1. The helper's own audio session (powershell.exe) was muted, low, or on a different output device from the music. The old code could also match and duck its own session. It is now never held (`MatchCandidates` skips the helper pid), and a muted or low own session is repaired at clip start and logged.
2. The song changed mid-spot (early starts always do). If the new song's audio opened a new session that was not held, it played at full volume over the voice. Spot 2 is the only plain-duck spot that crosses a track change this way. Now logged 1 s after the change.
3. A device or routing mismatch (Chrome and the helper on different outputs).
4. Perception (the voice at 17 s lost under a full-volume song).

**New logging, every spot and stinger** (PC console and Supabase `dj_helper_events`):

- `clip file: <full path> (exists, N bytes ...)` (or `NOT FOUND or unreadable`)
- `playing <clip> (x s) at voice volume 1.00` and `clip start: ... output device '<name>'; music held: <app pid original now>`
- `clip +1.0s: player volume ..., muted=False ...; peak so far ...; own session ...` (player volume and the helper session's real meter peak 1 s in)
- `audio sessions: ...` (all render sessions, volume, mute, peak) at start, and `audio 1 s after the track change (<song>): music held: ...`
- `clip done: <clip> played to position P of D s; own audio peak max X; audible=yes; OK`
- Silence or a short play logs `WARNING: no sound measured ...` or `WARNING: <clip> is NOT counted as played (<why>)`, and `spot_end` carries `played=False`.
- `spot_end` detail: `played=<..>; clips=[name pos=x/y s peak=.. audible=.. ...]`, so the played position in seconds is in telemetry.

Reproduce with `pwsh tools/sim_dryrun.ps1 -SilentClip spot-02-santa-back.mp3` (WARNING, `played=False`) or `-ShortClip spot-02-santa-back.mp3`.

**Jeff's steps (PC):** `git pull`, press Q on any running helper, double-click `helper/Start-DryRun.bat` (EventKey `clb-dryrun-4`), start Apple Music on John Williams, send Go Live, and send the helper log after the run. The box agent uses `--event-key clb-dryrun-4 --run dryrun-4` and makes no TTS call without a credit OK.

**At the spot 2 break (We Wish You a Merry Christmas to Jingle Bell Rock) watch for:** `SPOT (early start, 5.x s left ...): spot 02`, `clip file: ...spot-02-santa-back.mp3 (exists, 416,957 bytes`, `holding browser volume`, `clip start: ... output device`, `clip +1.0s: ...`, `audio 1 s after the track change`, and `clip done: ... audible=yes; OK` (or a WARNING). Also say whether you heard it.

## Dry run 3 (fixes from dry run 2; EventKey `clb-dryrun-3`)

Built December 7, 2026 (America/Denver) from Jeff's dry-run-2 notes (t179u), then **re-based on pinned song breaks** the same day (Jeff t182u: "Pinning makes the most sense and you shouldn't have to run any more timing simulations that way"). Zero ElevenLabs credits. Same spots 1-3 and the same clips; only the helper timing, the pause, the config and `tools/live_update.py` changed. Supabase rows and the repo clip from dry run 2 are left as they are (new EventKey, so they are ignored).

| Dry run 2 finding | Root cause | Fix |
|---|---|---|
| No early start fired (spot 2, spot 3 and the Faith Noel stinger all went at the song boundary). | Most likely the early-start check preferred the player's reported timeline over the duration table. This is a **hypothesis**: the Apple Music web player reports a stale or frozen timeline on the desk test, and the old sims only modelled a clean one. The check also ran only at the 0.5 s loop tick plus a possible 2.5 s sync block. | **The duration table is now the primary clock** (`UseTimelineForTrackEnd` false; set it true only to use the player timeline as a fallback). When a spot or stinger is due, or could become due, and the predicted end is within 25 s (`FineWindowSeconds`), the loop polls every 100 ms (`FinePollMilliseconds`; never more than 250 ms), defers the network sync, fires at predicted end minus the lead, and **re-verifies the same song is still playing right before firing** (a skipped song cancels the early start). The log prints `early-check` lines and the heartbeat shows `timeline=...; fine=...`, so if it still does not fire we can see why. |
| The pause let a split second of the next song through. | The pause happened at or after the song change (boundary detection lag), with only a 250 ms fade. | **Pause boards fade Chrome's per-app volume (Core Audio) to 0 over ~500 ms (`PauseFadeLeadMs`) ending at the predicted end**, pause, hold at 0 until the board ends and the music resumes, then restore. With no prediction, volume is muted instantly at boundary detection (before the clips are opened). In early-start split-board `later` mode the music (the next song, ducked under the lead-in) is **faded to 0 under the end of the lead-in** instead of a hard pause. If per-app volume is unavailable the helper pauses `PauseNoVolumeLeadSeconds` (0.3 s) before the predicted end. `PauseEndBiasSeconds` (0.0) shifts the predicted end if your PC shows a consistent offset. |
| Spot 3 landed on Deck The Halls, past Run Run Rudolph. | Placement was a gap rule (min gap, songs between spots), so a few seconds moved a spot a whole song. | **Pinned breaks (t182u):** spot 3 fires at Run Run Rudolph -> Holly Jolly Christmas, spot 2 at Relient K -> Jingle Bell Rock, S-FN at Faith Noel -> Relient K. No gap rule places them (`MinGapMinutes` is only a guard for unpinned items). See the pinned-break section below. |
| `wait-until` armed anchor was 66 s late for spot 3's clip. | The fallback fired while the predecessor track was still playing, and the prepare-to-TTS step was done by hand 66 s later. | `wait-until` polls telemetry every ~2 s in the last minute and, if the predecessor track is still playing when the fallback passes, keeps waiting for the real anchor (hard cap +60 s). **Prepare then TTS must be immediate** (the `prepare` output now says DO IT NOW): the clip has to be generated, converted and published within the spot's lead window. |
| Supabase read "did not include" the live clip; the clip was first seen via the GitHub API. | **Windows PowerShell 5.1 `ConvertFrom-Json` does not unroll a top-level JSON array**, so `@($text \| ConvertFrom-Json)` is a one-element array holding the array. The helper then saw 1 row with no fields (0 usable). PowerShell 7 unrolls, so the old sims passed. | New `ConvertFrom-JsonArray` used by `Read-SupabaseLive`. Reproduced in the sim with `-PS51Json` (old helper keeps the verified clip and logs `this listing (via supabase) does not include it`; new helper reads Supabase). |

**Fine-wait timing** ("tick") is separate from the 15 s status lines: the telemetry heartbeats were 60.3-60.5 s apart, so the loop itself was not starved.

**Pinned breaks (supersedes the MinGap 4:00 landing changes).** Each pin is `{from song -> into song}` in the run-of-show file, matched on title AND artist. The spot starts `EarlyStartSeconds` (about 5.9 s with the helper's lead) before the end of the `from` song (table clock) and ducks into the `into` song. Dry run 3 pins (`helper/run-of-show.dryrun.json`; `tools/check_pins.ps1 -RunOfShow helper/run-of-show.dryrun.json` prints them):

| Item | Leaves | Ducks into | Nominal fire (from Go Live at John Williams) |
|---|---|---|---|
| Spot 1 | opener marker (Cole), 90 s in | Next to Faith Noel | +2:36 |
| S-FN stinger (placeholder, skipped while the file is missing) | Faith Noel | Relient K: We Wish You a Merry Christmas | +7:32 (10 s before the end) |
| Spot 2 | Relient K: We Wish You a Merry Christmas | Bobby Helms: Jingle Bell Rock | +9:50 |
| Spot 3 (live board, lead-in ducked, then pause) | Kelly Clarkson: Run Run Rudolph | Michael Bublé: Holly Jolly Christmas | +14:27 |

If a pinned break is missed (the song was skipped or played out of order), the spot fires at the next song boundary and logs `song boundary (late)`; spot 3 with no clip and no lead-in or stand-in is skipped rather than replaced by another canned spot. **Doc conflict:** `docs/run-of-show.md` used to plan spot 3 on Pentatonix: Deck The Halls (73%, the gap rule); dry run 2 matched that old plan, not Jeff's expectation. Spot 3 is now pinned at Run Run Rudolph -> Holly Jolly Christmas, as Jeff expected.

**Live update for spot 3 (timed worker).** The wake is computed from the pinned break, not gap math: `tools/live_update.py ... --pin-slot 03` takes the latest real track start in the telemetry at or before Run Run Rudolph (Faith Noel is the first full-length anchor; Cole's cut start is ignored), adds the table durations through Run Run Rudolph, subtracts the 5.9 s early start for the fire time F, and wakes at F - 160 s (prepare -> TTS -> publish -> visible to the helper) - 40 s margin = F - 200 s. Nominal wake is about +11:07 from Go Live; with the Jingle Bell Rock start as the anchor it is that start + 3:56.

### Jeff's steps (PC) for dry run 3

1. `git pull` (or Download ZIP and replace files). Changed: `helper/DJSanta.ps1`, `helper/run-of-show.dryrun.json`, `helper/run-of-show.json` (night list, pinned), `docs/`, `tools/`.
2. Close any running helper window (press Q).
3. Double-click **`helper/Start-DryRun.bat`**. EventKey `clb-dryrun-3` is already in the config.
4. Check the startup log: `Early starts: ...` (table clock primary), then `spot 02 pinned: fires 5 s before the end of 'We Wish You a Merry Christmas' ... ducking into 'Jingle Bell Rock'`, `spot 03 pinned: ... 'Run Run Rudolph' ... 'Holly Jolly Christmas'` and the S-FN stinger line (pinned, file missing, skipped). If those lines are missing, the old helper is still running.
5. Start Apple Music on track 2 (John Williams) and send "Go Live" (same as dry run 2). The box agent does `prepare` and TTS **immediately** for spot 3 once the helper logs the anchor.
6. After the run, send the helper log (the `early-check`, `PAUSED` and `Quiet pause` lines are the ones to look at).

### Expected dry run 3 timeline (sim, start at John Williams, realistic timing)

| From Go Live | What happens |
|---|---|
| +2:36 | Spot 1 (90 s into Cole), Next to Faith Noel about +3:09 |
| +7:32 | Stinger S-FN window (pinned: Faith Noel -> Relient K; not recorded, skipped) |
| +9:50 | Spot 2: ducked, 5.9 s before Relient K ends, over the start of Jingle Bell Rock |
| +14:27 | Spot 3: lead-in starts 5.9 s before Run Run Rudolph ends (ducked under the outro); Holly Jolly Christmas starts under the lead-in tail and fades to 0 (about +14:35), pause, then bed + live clip |

Sanity sims (one run each, no Monte Carlo): `tools/sim_dryrun.ps1 -Scenario live -PS51Json` fired spot 2 at +9:49.7 and spot 3 at +14:27.4; `-Scenario stinger` added the stinger at +7:31.5 on a different break; `-DropSlots 5` (Relient K never plays) fired spot 2 late at the Jingle Bell Rock boundary and spot 3 on time; `-DropSlots 7` fired spot 3 late at the Holly Jolly Christmas boundary.

Sim results (new helper, PS 5.1 JSON emulation): live, missing, nostandin, late, supadown, stinger, start at Cole or Faith Hill, `-SplitPauseAt songend`, `-DurationErrorSec +/-1.5`, detect lag 0 and 1.9 s, stress timing (2.5 s sync, 150 ms step), no per-app volume: every scenario consumes spots 1-3 with no bed/music overlap and no loop errors.


### Dry run 3 results (Mon Dec 7, 2026, Go Live 19:32:13.8 MST)

Jeff: no ElevenLabs credits for dry run 3, so no TTS and no live clip was published. Spot 3 played the pre-recorded lead-in plus the stand-in. Apple Music was paused on Pentatonix: Deck The Halls at Go Live and moved to John Williams at 19:32:38.6, so offsets are given from the John Williams start.

**Benchmark (agent, slot 03)**

| Step | Wall clock (MST) | Since wake |
|---|---|---|
| Wake (`wait-until --pin-slot 03`) | 19:44:51.282 | 0.0 s |
| Board read | 19:44:51.731 | +0.4 s |
| Text ready (draft only) | 19:44:51.733 | +0.5 s |
| TTS / publish | not done (no credit OK) | – |

Draft live text (template A1-6, 128 billed characters, not recorded): "Last I checked, Team Jingle Jammers is one square from bingo! All three spots still up for grabs. No celebrating YET! Jingle UP!"

**Fire times vs the 5 s-early target (telemetry `dj_helper_events`)**

| Item | Start (MST) | Prior song end (helper `song_end_est`) | Seconds before end | From John Williams start |
|---|---|---|---|---|
| Spot 1 (opener marker) | 19:35:15.417 | – (90.5 s into Cole) | – | +2:36.8 |
| S-FN | no telemetry (clip not recorded; a skipped stinger only writes the PC log) | Faith Noel ended ~19:40:27 | – | – |
| Spot 2 (Relient K -> Jingle Bell Rock) | 19:42:34.763 | 19:42:40.558 | 5.80 s | +9:56.1 |
| Spot 3 (Run Run Rudolph -> Holly Jolly Christmas) | 19:47:15.410 | 19:47:21.218 | 5.81 s | +14:36.8 |

Both spots logged "early start, 5.9s left (duration table)" and their pinned break, so the early starts and the pinned placement worked. No `sync_error`, `clip_seen` or `clip_played` rows. Telemetry has no pause/fade event; check the PC log for the pause. Some rows reached the database late: Faith Noel +23 s and Jingle Bell Rock +15 s (both "seen during a spot").

**Wake bug and fix.** The worker woke at 19:44:51.3, only 144 s before spot 3 fired, instead of 200 s. Two causes:
1. The wait loop stopped re-reading telemetry once it had any telemetry anchor. It latched onto the pre-show John Williams start and never moved on to Faith Noel, Relient K or Jingle Bell Rock.
2. From John Williams it added the table durations of slots 3-7, including Cole's full 192 s. Cole is cut at the opener skip and actually played about 131 s.

Fix (Dec 7, evening):
- `wait-until` keeps re-reading telemetry after anchoring and retargets on every newer `track_change`.
- The anchor is the latest started song at or before the pinned "leaves" song, preferring the leaves song's own start (Run Run Rudolph for slot 03).
- A song whose next start is in the telemetry counts its actual played length (next start minus this start), so Cole counts about 2:11. A cut song with no next start yet (Cole's opener, the slot 21 Silent Night bit) uses an as-played estimate (opener: 90 s + the mid-clip Next, about 122 s; slot 21: about 27 s), never the full table length.
- Rows are timed by their own event timestamp `at`, not `received_at`.

Replay: `python3 tools/replay_wake_test.py` (replays the recorded clb-dryrun-3 rows from Supabase `dj_helper_events`, read with the anon key). Simulating the fixed worker second by second, it wakes at **19:43:53.6 MST**, anchored on Jingle Bell Rock (Run Run Rudolph had not started yet). With Run Run Rudolph's own start the computed wake is 19:43:55.3, 200 s before the 19:47:15.4 fire.

## What changed since dry run 1

| Dry run 1 problem | Dry run 2 fix |
|---|---|
| Spot 3's live clip missed because the agent's scheduler wake fired 9.5 min late. | **No scheduler routines.** At Go Live the agent starts a box-side wait (`tools/live_update.py wait-until`) that sleeps to the wake and anchors on a **real track start** reported by the helper's telemetry. If telemetry is missing, it uses a Go Live offset. |
| The 20 s GitHub API sync blew the 60/hr unauthenticated limit (403 at 23:32:07). | Live clips are now listed in **Supabase `public.dj_live_clips`**, polled every 20 s with the public anon key. Audio stays on GitHub (raw URL, sha256-verified). The GitHub manifest is a fallback, read every 3 min, or every 60 s while Supabase is failing. |
| Spot 1 fired at the top of Cole. | `trigger.after_seconds: 90`: spot 1 fires 90 s of played time into The Christmas Song, then does the same mid-clip Next to Faith Noel. |
| Spots started at song boundaries. | **Early starts (approved by Jeff Dec 6, 5 s standard).** Ducked spots, split-board lead-ins and stingers start about 5 s before the prior song ends. Timing comes from `helper/track-durations.json`, counted from the detected track start. |
| No PC-side visibility from the box. | **Telemetry** rows go to `public.dj_helper_events`: go_live, track_change, spot_start/end, clip_seen/played, sync_error, and a heartbeat every 60 s. |

## Jeff's steps (PC)

1. Get the new helper: GitHub → jtpenoyer/dj-santa → Code → **Download ZIP**. Unzip it over your existing `dj-santa` folder and replace the files. If you use git instead, run `git pull`. The new and changed files are `helper/DJSanta.ps1`, `helper/config.dryrun.json`, `helper/config.json`, `helper/run-of-show.dryrun.json`, `helper/run-of-show.json` and `helper/track-durations.json`.
2. Close any running helper window (press Q).
3. Double-click **`helper/Start-DryRun.bat`** (it runs `-ConfigPath config.dryrun.json -Live -ResetState`). Nothing else to configure: EventKey is `clb-dryrun-2`, and the Supabase URL and public anon key are already in the config.
4. In the helper window, check these startup lines:
   - `Track durations: 48 tracks (4 unconfirmed)`
   - `Telemetry: on -> dj_helper_events (event clb-dryrun-2 …)`
   - `spot 01 waits for the opener marker: 'The Christmas Song' by 'Nat King Cole', 90 s into the song`
   - `stinger S-FN … [NOT RECORDED YET (will be skipped cleanly)]`
   - `Early starts: on`
5. Start Apple Music on **track 2** (John Williams), then send **"Go Live"**. Don't touch anything else.

## Expected timeline (fake-clock sim through the real helper code, catalog song lengths)

| From Go Live (start at JW, track 2) | Start at Cole instead | What happens |
|---|---|---|
| +1:04 | +0:00 | Cole starts (track clock starts) |
| **+2:34** | **+1:30** | **Spot 1**: ducked over Cole at 90 s. Next at clip 32.3 s, so Faith Noel starts about +3:08. Instant restore at clip end (about 22.9 s into Faith Noel). |
| +7:30 | +6:26 | Stinger S-FN would play 10 s before Faith Noel ends. Not recorded yet, so it logs one line and is skipped. |
| **+9:47** | **+8:43** | **Spot 2**: ducked, starts about 5.6 s before Relient K (We Wish You) ends and rides over the Jingle Bell Rock intro. |
| **+16:27** | **+15:22** | **Spot 3**: split board. Lead-in starts about 5 s before Holly Jolly Christmas ends, ducked under the outro. The music pauses after the lead-in (Pentatonix plays about 3 s ducked under the lead-in tail). Then bed + live clip, bed off, resume about +16:48. Autopilot stops; the music keeps playing. |

If Jeff starts at track 1 (Faith Hill), add 5:07 to the JW column (spot 1 +6:41, spot 2 +13:54, spot 3 +20:34). The **anchor** below follows the real songs whichever track he starts on.

Sim scenarios that pass (`pwsh -NoProfile -File tools/sim_dryrun.ps1 -Scenario …`):
- live (start at JW, Cole or Faith Hill)
- missing (lead-in + stand-in)
- nostandin (lead-in alone, ducked)
- late (clip after spot 3 is logged only)
- supadown (Supabase 503, so the clip comes via the GitHub manifest fallback; seen 48 s after publish)
- stinger (with a stand-in file: plays 9.3 s before Faith Noel ends)
- `-SplitPauseAt songend`
- `-DurationErrorSec ±1.5` (early starts land 4.1–7.1 s before the real end)

None of them has a bed/music overlap.

## Agent procedure (box): timed live update without the scheduler

At **Go Live** (Jeff's chat message), the agent starts the wait on the box in the background and keeps its own turn alive. TTS goes through the ElevenLabs MCP, so a detached process can't make that call; the agent must be awake at the wake.

```bash
cd /workspace/dj-santa
python3 tools/live_update.py wait-until --event-key clb-dryrun-3 --pin-slot 03 \
    --fallback-go-live <GO LIVE HH:MM:SS> --fallback-offset 11:00 \
    --then-prepare --run dryrun-3 --slot 03 --fresh
```

- Run it with Shell `block_until_ms: 0`, then AwaitShell with `pattern: "WAKE target="` (about 11 min; one AwaitShell can wait up to 13 min).
- **Anchor (pinned break):** spot 3 is pinned to Run Run Rudolph -> Holly Jolly Christmas. `--pin-slot 03` reads that break from `helper/run-of-show.dryrun.json` (`--ros` for another file), takes the latest real `track_change` row at or before Run Run Rudolph (Faith Noel, Relient K, Jingle Bell Rock or Run Run Rudolph itself; Cole is ignored because it is cut), adds the table durations through Run Run Rudolph for the predicted end, and wakes `--pipeline 160` + `--margin 40` s before the spot's fire time (end - `--fire-lead` 5.9 s). The wait re-reads telemetry every 15 s (every ~2 s in the last minute) and retargets as soon as a later anchor row appears, **including after it has already anchored** (fixed after dry run 3; see Dry run 3 results). Songs already finished count their actual played length from the next song's start, and cut songs (Cole's opener) use an as-played estimate instead of the full table length.
- **Fallback:** with no usable telemetry row yet, the target is Go Live + 11:00. If an anchor row appears later it takes over; if the fallback arrives while the previous song is still playing, the worker keeps waiting (hard cap +60 s).
- At the wake it prints `WAKE target=… actual=… drift=±N s`, then runs `prepare` immediately (wake mark = actual wake, drift in the note).
- Then: one ElevenLabs call (`generations_count` 1), mark `TTS requested`, poll, then `live_update.py publish --run dryrun-3 --slot 03 --event-key clb-dryrun-3 --url '<master_url>'`. Publish pushes to GitHub, waits for raw to serve the same sha256, inserts the Supabase row, confirms the anon SELECT sees it, and prints totals.
- **Deadline:** the row must be visible to the helper before spot 3 fires (the pinned break: 5.9 s before Run Run Rudolph ends); the margin above targets about 40 s of slack. Check it any time: `python3 tools/live_update.py wake-time --event-key clb-dryrun-3 --pin-slot 03` prints the wake and the fire time. If it would be late, don't publish; the helper plays lead-in + stand-in.
- Watch the PC from the box: `python3 tools/live_update.py events --event-key clb-dryrun-3` shows track starts, predicted ends, spots, clips seen/played, sync errors and the last heartbeat.

For the night, the same pattern applies per live slot: `--ros helper/run-of-show.json --pin-slot 05` (and 07, 09, 11, 13, 14) wakes from that slot's pinned break; Go Live offsets are only the fallback.

## Supabase (project kyzbktbicjmxcgkcdrvh, anon key only)

**`public.dj_live_clips`** columns:
- `id`
- `event_key`: `^[A-Za-z0-9_-]{3,64}$`
- `slot`: `^([0-9]{2}|OT[0-9]{1,2}|next)$`
- `url`: ≤ 300 chars, must be `https://raw.githubusercontent.com/jtpenoyer/dj-santa/main/live/<event_key>/<slot>-….mp3`, no `..`
- `sha256`: 64 hex chars
- `size_bytes`: 1 KB–10 MB
- `duration_s`: 0–120 s
- `created_at`: default now()

Rules:
- RLS on. anon can SELECT and INSERT only; there are no update or delete grants or policies.
- The insert policy requires `created_at` within ±2 min of now and repeats the key, slot and URL checks.
- A flood-guard trigger allows at most 30 rows per event_key in 10 min.
- The helper takes the newest row per slot. It re-checks the URL prefix (https, host raw.githubusercontent.com, path /jtpenoyer/dj-santa/, plain .mp3, no `..`/`?`/`%`), downloads it, and plays it only if the sha256 matches.
- A slot-15 row counts as the final flag. The GitHub manifest's `final` is read every 3 min as well.

**`public.dj_helper_events`** columns:
- `id`, `event_key`
- `at`: PC wall clock with offset
- `kind`: go_live, track_change, spot_start, spot_end, clip_seen, clip_played, sync_error or heartbeat
- `title`, `artist`: ≤ 200 chars
- `slot`: ≤ 16 chars, `[A-Za-z0-9_-]`
- `detail`: ≤ 1000 chars
- `received_at`: default now(); a forged value is refused

Rules:
- anon can SELECT and INSERT only. The insert policy requires `at` within ±6 h, an allowed kind and a valid key.
- A flood guard allows at most 400 rows per event_key in 10 min.
- The helper sends from a background runspace, so playback never waits on the network:
  - batches of up to 50 rows, 4 s timeout
  - backoff from 2 s to 60 s on network or 5xx errors
  - a refused row is retried alone once, then dropped
  - the queue is capped at 300
  - `sync_error` at most once a minute

The anon key is the public one the leaderboard site already ships. No service key exists anywhere in the repo or configs. `tools/dj_supabase.py` refuses any key whose role isn't `anon`.

## Early starts: how the helper times them

Apple Music web reports no song position, so:
- At every song change, the helper starts a track clock: the start time plus played seconds, counted only while the session reports Playing.
- Changes that happen while a spot is playing are caught by an in-spot watcher (every 250 ms), so the clock stays right after early or ducked spots.
- The length comes from `helper/track-durations.json`, matched on title AND artist (loose: case, quotes and punctuation ignored).

Remaining = length − played. The spot fires when remaining ≤ 5 s + fade-down 0.7 s + pre-roll 0.2 s, which puts the voice about 5 s before the end. Plain pause boards with no lead-in fire at 1 s.

**Pinned breaks decide which song end it fires on.** The early start above is the timing; the *placement* (which song's end) comes from the item's `breaks` (Jeff t182u): the early-start check only fires for a spot when the playing song is the pin's `from` song and the next song is its `to` song (title AND artist). `Test-PinsPassed` retires a pin whose landing song already played (logged), and a spot that missed its early start fires at the boundary into the `to` song (`song boundary (late)`). Stingers use the same pins; one break never carries two items. See `docs/run-of-show.md` (Pinned break map) and `tools/check_pins.ps1`.

**Fallback to the song boundary:**
- the length is unknown
- the helper didn't see the song start
- the music paused outside a spot for 2 s or more
- played time ran 3 s past the table length

**Switches** in the config:
- `EarlyStartEnabled` (true)
- `EarlyStartSeconds` (5)
- `SplitLeadInEarly` (true): lead-in 5 s early, ducked. **On by default** unless it causes problems.
- `SplitPauseAt`:
  - `before` (default since dry run 5): music reaches silence `SplitSilenceLeadSeconds` (0.8 s, raised from 0.3 s after dry run 5) before the predicted song end, player paused at the song end; detected earlier song change = mute + pause now.
  - `songend`: pause at song end, under the rest of the lead-in.
  - `later` (old default, dry run 4 bug): pause after the lead-in or at song end, whichever is later.

**Unconfirmed lengths** (Jeff's screenshot only; no catalog match):
- AFROPIANO, Santa Claus Is Comin to Town (3:36)
- Basshunter, Jingle Bells (2:45)
- Music Now (trap), You're A Mean One Mr. Grinch! (1:59)
- Music Now (trap), Here Comes Santa Claus (2:26)

The other 44 match the Apple Music catalog within 1 s.
