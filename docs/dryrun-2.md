# Dry run 2 and 3 (spots 1–3, Supabase live clips, early starts, telemetry)

All times are America/Denver (MST). Built December 6–7, 2026 after dry run 1. Zero ElevenLabs credits were spent building or testing this.

## Dry run 3 (fixes from dry run 2; EventKey `clb-dryrun-3`)

Built December 7, 2026 (America/Denver) from Jeff's dry-run-2 notes (t179u). Zero ElevenLabs credits. Same spots 1-3 and the same clips; only the helper timing, the pause, the config and `tools/live_update.py` changed. Supabase rows and the repo clip from dry run 2 are left as they are (new EventKey, so they are ignored).

| Dry run 2 finding | Root cause | Fix |
|---|---|---|
| No early start fired (spot 2, spot 3 and the Faith Noel stinger all went at the song boundary). | Most likely the early-start check preferred the player's reported timeline over the duration table. This is a **hypothesis**: the Apple Music web player reports a stale or frozen timeline on the desk test, and the old sims only modelled a clean one. The check also ran only at the 0.5 s loop tick plus a possible 2.5 s sync block. | **The duration table is now the primary clock** (`UseTimelineForTrackEnd` false; set it true only to use the player timeline as a fallback). When a spot or stinger is due, or could become due, and the predicted end is within 25 s (`FineWindowSeconds`), the loop polls every 100 ms (`FinePollMilliseconds`; never more than 250 ms), defers the network sync, fires at predicted end minus the lead, and **re-verifies the same song is still playing right before firing** (a skipped song cancels the early start). The log prints `early-check` lines and the heartbeat shows `timeline=...; fine=...`, so if it still does not fire we can see why. |
| The pause let a split second of the next song through. | The pause happened at or after the song change (boundary detection lag), with only a 250 ms fade. | **Pause boards fade Chrome's per-app volume (Core Audio) to 0 over ~500 ms (`PauseFadeLeadMs`) ending at the predicted end**, pause, hold at 0 until the board ends and the music resumes, then restore. With no prediction, volume is muted instantly at boundary detection (before the clips are opened). In early-start split-board `later` mode the music (the next song, ducked under the lead-in) is **faded to 0 under the end of the lead-in** instead of a hard pause. If per-app volume is unavailable the helper pauses `PauseNoVolumeLeadSeconds` (0.3 s) before the predicted end. `PauseEndBiasSeconds` (0.0) shifts the predicted end if your PC shows a consistent offset. |
| Spot 3 landed on Deck The Halls, past Run Run Rudolph. | Gap 4:17 from spot 2's end was under the 5:00 minimum at the Run Run Rudolph end. | `MinGapMinutes` **4** in `config.dryrun.json` and `config.json` (night). See the landing changes below. |
| `wait-until` armed anchor was 66 s late for spot 3's clip. | The fallback fired while the predecessor track was still playing, and the prepare-to-TTS step was done by hand 66 s later. | `wait-until` polls telemetry every ~2 s in the last minute and, if the predecessor track is still playing when the fallback passes, keeps waiting for the real anchor (hard cap +60 s). **Prepare then TTS must be immediate** (the `prepare` output now says DO IT NOW): the clip has to be generated, converted and published within the spot's lead window. |
| Supabase read "did not include" the live clip; the clip was first seen via the GitHub API. | **Windows PowerShell 5.1 `ConvertFrom-Json` does not unroll a top-level JSON array**, so `@($text \| ConvertFrom-Json)` is a one-element array holding the array. The helper then saw 1 row with no fields (0 usable). PowerShell 7 unrolls, so the old sims passed. | New `ConvertFrom-JsonArray` used by `Read-SupabaseLive`. Reproduced in the sim with `-PS51Json` (old helper keeps the verified clip and logs `this listing (via supabase) does not include it`; new helper reads Supabase). |

**Fine-wait timing** ("tick") is separate from the 15 s status lines: the telemetry heartbeats were 60.3-60.5 s apart, so the loop itself was not starved.

**Landing changes at MinGap 4:00** (`tools/playlist_*_sim` style cadence, gap measured from spot end; spot 1 is unchanged): 13 of 14 night landings move one song earlier. Examples: spot 2 lands over the Faith Noel end into Relient K (was Jingle Bell Rock, 12:16 into the night clock), spot 3 lands on Run Run Rudolph (was I Saw Three Ships at the old 5:00; dry-run 2 showed Deck The Halls), spot 4 on I Saw Three Ships, spot 5 on God Rest Ye, spot 6 on You're A Mean One, spot 7 on Jingle Bells, spot 8 on 12 Days of Christmas, spot 9 on Sleigh Ride, spot 10 on It's The Most Wonderful Time, spot 11 on Santa Claus Is Coming To Town, spot 12 on Rudolph (Ben Rector), spot 13 on Carol Of The Bells, spot 14 on Heatmiser. **Spot 2 now coincides with the planned Faith Noel stinger window; the spot wins and the stinger is skipped.** A gap near 4.2-4.3 would keep spot 2 on Jingle Bell Rock and spot 3 on Run Run Rudolph, but the sim shows those spots then fall back to song-boundary starts (no early start), so 4.0 was kept as instructed.

### Jeff's steps (PC) for dry run 3

1. `git pull` (or Download ZIP and replace files). Changed: `helper/DJSanta.ps1`, `helper/config.dryrun.json`, `helper/config.json`, `helper/run-of-show.dryrun.json`, `helper/Start-DryRun.bat`.
2. Close any running helper window (press Q).
3. Double-click **`helper/Start-DryRun.bat`**. EventKey `clb-dryrun-3` is already in the config.
4. Check the startup `Early starts: ...` line (it now says the table clock is primary, with the fine window and pause fade).
5. Start Apple Music on track 2 (John Williams) and send "Go Live" (same as dry run 2). The box agent does `prepare` and TTS **immediately** for spot 3 once the helper logs the anchor.
6. After the run, send the helper log (the `early-check`, `PAUSED` and `Quiet pause` lines are the ones to look at).

### Expected dry run 3 timeline (sim, start at John Williams, realistic timing)

| From Go Live | What happens |
|---|---|
| +2:36 | Spot 1 (90 s into Cole), Next to Faith Noel about +3:09 |
| +7:26 | Stinger S-FN window (not recorded, skipped) |
| +7:36 | Spot 2: ducked, about 5.9 s before Faith Noel ends, over the start of Relient K (landing changed by the 4:00 gap) |
| +11:59 | Spot 3: lead-in starts about 5.9 s before Jingle Bell Rock ends; Run Run Rudolph plays ducked under the lead-in tail and fades to 0 under its end (+12:08), then bed + live clip |

Sim results (new helper, PS 5.1 JSON emulation): live, missing, nostandin, late, supadown, stinger, start at Cole or Faith Hill, `-SplitPauseAt songend`, `-DurationErrorSec +/-1.5`, detect lag 0 and 1.9 s, stress timing (2.5 s sync, 150 ms step), no per-app volume: every scenario consumes spots 1-3 with no bed/music overlap and no loop errors.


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
python3 tools/live_update.py wait-until --event-key clb-dryrun-2 \
    --anchor "Jingle Bell Rock" --anchor-artist "Bobby Helms" --after 20 \
    --fallback-go-live <GO LIVE HH:MM:SS> --fallback-offset 10:00 \
    --then-prepare --run dryrun-2 --slot 03 --fresh
```

- Run it with Shell `block_until_ms: 0`, then AwaitShell with `pattern: "WAKE target="` (about 10–11 min; one AwaitShell can wait up to 13 min).
- **Anchor:** the helper's real `track_change` row for Jingle Bell Rock (the song right after spot 2). Its `at` is the PC-detected start time. The wake is 20 s after that, about Go Live + 10:12 when starting at JW. The wait re-reads telemetry every 15 s and retargets as soon as the row appears.
- **Fallback:** with no telemetry anchor yet, the target is Go Live + 10:00. If the anchor row appears later, it takes over.
- At the wake it prints `WAKE target=… actual=… drift=±N s`, then runs `prepare` immediately (wake mark = actual wake, drift in the note).
- Then: one ElevenLabs call (`generations_count` 1), mark `TTS requested`, poll, then `live_update.py publish --run dryrun-2 --slot 03 --event-key clb-dryrun-2 --url '<master_url>'`. Publish pushes to GitHub, waits for raw to serve the same sha256, inserts the Supabase row, confirms the anon SELECT sees it, and prints totals.
- **Deadline:** the row must be visible about 40 s before spot 3, which is the predicted end of Holly Jolly Christmas. To get the exact deadline: `python3 tools/live_update.py wake-time --event-key clb-dryrun-2 --anchor "Holly Jolly" --before-end 45`. This only works once Bublé has started. Before that, use Jingle Bell Rock start + 5:50. If it would be late, don't publish; the helper plays lead-in + stand-in.
- Watch the PC from the box: `python3 tools/live_update.py events --event-key clb-dryrun-2` shows track starts, predicted ends, spots, clips seen/played, sync errors and the last heartbeat.

For the night, the same pattern applies per live slot: anchor each wake on a track that starts 5–6 minutes before that slot's spot, with Go Live offsets as fallback.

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
  - `later` (default): pause after the lead-in or at song end, whichever is later.
  - `songend`: pause at song end, under the rest of the lead-in.

**Unconfirmed lengths** (Jeff's screenshot only; no catalog match):
- AFROPIANO, Santa Claus Is Comin to Town (3:36)
- Basshunter, Jingle Bells (2:45)
- Music Now (trap), You're A Mean One Mr. Grinch! (1:59)
- Music Now (trap), Here Comes Santa Claus (2:26)

The other 44 match the Apple Music catalog within 1 s.
