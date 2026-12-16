# DJ Elf King autopilot

Jeff is in a car playing bingo for the whole event, so the Windows helper runs the show on its own: about 1 to 1.5 hours plus overtime, with nobody at the keyboard. This page covers how it behaves, the files and naming, the live-clip manifest, the timing contract for the box that publishes live clips, and a desk test to run this week.

## How it behaves

1. **Start.** Double-click `helper\Start-DJSanta.bat` (with `"DryRun": false` in `helper\config.json`, or run `Start-DJSanta.bat -Live`), then start the Apple Music playlist in the browser. Share the **entire screen with sound** in Discord.
2. **Welcome.** If the helper sees the playlist start (the first time music plays near the top of a song), it plays spot 1 right away. If you start the helper in the middle of a song, the welcome waits for the next song change, or at most `FirstSpotMaxWaitMinutes` (4 min).
3. **Pinned song breaks (Jeff t182u, Dec 7, 2026).** The helper polls the Windows media session for the browser (title, artist, playing/paused) every 0.5 s. Every spot 02–14 and every stinger fires at a fixed planned song break: the run-of-show item has `"breaks": [{"from": {title, artist}, "to": {title, artist}}]` and the spot starts `EarlyStartSeconds` before the end of the `from` song (table clock) and ducks into the `to` song. Several breaks on one item are alternatives (the first one reached wins; spot 12 has two). One break carries one item, and no stinger shares a break with a spot (`tools/check_pins.ps1` checks the file). Spot 1 keeps its opener trigger (`after_seconds` 90). Overtime items use `"any_break": true` with `"min_songs"` 2 (next song break). `first_pass_only` counts a break once; `on_miss: skip` drops an item whose break was skipped (spot 13). **Missed break** (song skipped or out of order): the spot fires at the next song boundary and logs `song boundary (late)`; if even that landing song has passed, the pin is retired with a log line. Config: `PinnedBreaks` (true; `false` restores the old gap rule) and `PinsEndAfterSlot` (35, the end of the final segment; later songs use the gap rule). The old gap rule (**N songs** `SongsBetweenSpots`, **and** at least `MinGapMinutes`, or `MaxGapMinutes` whatever the song count) now only places unpinned items and covers degraded modes (no media session, titles stuck, the finale).
   - **Confirmed on Jeff's desk test (Dec 2026): Apple Music web does not report song position.** Early starts therefore use the table clock (played seconds from the detected track start against `helper/track-durations.json`); the song boundary is the fallback. The pre-end pause (`UseTimelineForTrackEnd`) stays in the code in case another player does report a timeline, but it will not fire for Apple Music web.
   - For an unpinned item due because the max gap ran out, the helper waits up to `MaxBoundaryWaitSeconds` (4 min) for a song change, then plays the spot mid-song rather than go longer. Pinned items never do this: they wait for their break.
4. **Each spot follows its `mode` (`duck` or `pause`), set on the item in `helper\run-of-show.json` and overridable on a live clip in `manifest.json`.** Defaults: canned spots and spares **duck**; live leaderboard clips and the finale **pause**.
   - **Duck (radio talk-up):** the helper does **not** pause Apple Music. It looks at Core Audio sessions on **every active render device** (not only the default), and matches the one the Volume Mixer would show as Google Chrome (or Edge, Firefox, Apple Music). Matching uses, in order: the process name (GetProcessById, with a fallback to the exe path if that throws), the parent process (Chrome audio utility processes), the session identifier containing `chrome.exe`, the display name `Google Chrome`, the media session's SourceAppUserModelId, and an optional `AudioSessionMatch` regex in the config. If none of those hit and there is exactly one Active session with a peak that isn't the helper, that one is used. The log says which session was picked and why. It then fades that session's per-app volume down to `DuckLevel` (default 0.40, about −8 dB) over `FadeDownMs` (700 ms), waits `PreRollMs` (200 ms), plays the voice over the song intro, waits `TailMs` (400 ms), then fades back to the original volume over `FadeUpMs` (1800 ms). The voice plays at `DuckVoiceVolume` (default 1.0). If no session can be found or set, that spot **falls back to pause**, the log says so, and a one-time dump of every session is written to the log. Run `helper\List-AudioSessions.bat` while music plays for a readable copy.
   - **Pause (live boards and the finale):** a fade of Chrome's per-app volume to silence (`PauseFadeLeadMs`, about 500 ms, ending at the predicted song end; an instant mute at boundary detection when there is no prediction) if volume control is available, then a full pause held at volume 0, the clip (and for the finale, the sign-off too), a resume, and a short fade-in (`PauseFadeInMs`, 900 ms). Resume is checked once: if the session still says Paused, it retries. If the session API refuses, it falls back to the Play/Pause media key.
   - **Volume is always restored.** The original per-app volume is written to `helper\cache\duck-state.json` before any change, restored in a `try/finally` after every spot, restored if you press Q, and restored at the next startup if a previous run crashed mid-duck.
5. **Order.** The spots follow `helper\run-of-show.json`, which mirrors `docs/run-of-show.md`: spots 01 to 14, then OT1 to OT4. The finale (live slot 15 plus the sign-off) is triggered by the final flag, not by position.
6. **Live slots** (03, 05, 07, 09, 11, 13, 14, OT2, OT4) play the newest verified live clip. **If none is ready, the helper plays the next canned spot instead and holds the live slot** for the next gap. A held slot doesn't block anything, and the music never stops for it.
7. **Newest live clip wins.** At a live slot it plays the newest eligible clip and marks every live slot up to that clip's slot as done. Older clips, and clips for slots that have already passed, are skipped. A clip with slot `next` (a podium jump-in) plays at the very next gap, whatever was next.
8. **Final = 3rd bingo / game over (changed Dec 15, Jeff t330u).** When the manifest has `"final": true` (or a live entry has `"final": true`), the helper pauses and plays the newest final/slot-15 live clip, 400 ms, then the 3rd-bingo tail, and fades the music back in. Nothing finale-related plays here. It then runs the awards, closing and encore by itself, with no hotkeys (see "Awards, closing and encore" below). (The old behaviour, chimney reaction + sign-off right after the final clip and then stopping, only remains if `awards.enabled` is false.)
9. **Run out of canned spots before the game ends?** Every gap plays the newest unplayed live clip if there is one (OT5, OT6...). Otherwise it plays a spare (`spares` in run-of-show.json: intro-classic, evergreen-snowmen, intro-cookies), round-robin, never the same file twice in a row. If the box keeps an OT board coming every ~12 min, the night alternates live boards and spares, as run-of-show.md describes.
10. **Never dead air, never a crash.** Every loop iteration is wrapped in a try/catch. A broken clip is logged and skipped. A failed sync keeps whatever is already verified.
11. **Quit:** press **Q** in the helper window. No other keys. (The jump hotkeys and kill switch are gone.)
12. **Crash or restart:** progress is saved after every spot to `helper\cache\state-<EventKey>.json`, so a restart within 6 hours continues where it left off (the next spot fires at its pinned break; pins already passed are retired and logged). Use `-ResetState` to start over from spot 1. If a run died while the browser was ducked, the next start restores the original volume from `helper\cache\duck-state.json` and logs it.

### Edge cases

| Situation | What the helper does |
| --- | --- |
| Music is already paused when a spot is due | Waits `PausedGraceSeconds` (90 s). If it's still paused, plays the spot without touching the player (it never un-pauses music it didn't pause). |
| No browser media session (tab closed, wrong browser) | Logs it. Once the max gap passes, plays the spot (there's no music to pause). |
| Media session API unavailable (old Windows, WinRT error) | **Time-only mode:** spots every N × `AssumedSongMinutes` (clamped to min/max gap), paused and resumed with the Play/Pause media key. Start the music **before** the helper in this mode. |
| Track changes stop arriving (title stuck, untitled tracks, ads) | After `TrackStuckMinutes` (8) with no change while playing, it counts elapsed time as songs (`AssumedSongMinutes` = 3.5) and plays spots without waiting for a boundary, until a real track change shows up. |
| The same song repeats | Detected through the timeline (position jumps back to 0), when the site reports one. |
| Sync fails (Wi-Fi drop) | Keeps the clips it has already verified, retries every 60 s, and canned spots continue. |
| A manifest copy omits a clip that was already verified (stale raw CDN copy after an API rate limit) | The verified clip stays playable ("sticky"); logged once as "Keeping verified live clip". |
| Split live board (slot has a `leadin`), live clip ready | Pause, confirm paused, update bed on, lead-in, newest verified live clip for that slot, bed off, resume. See **Split live boards** below. |
| Split live board, no live clip ready at its boundary (LIVE night list) | **Missed-update stand-ins (Jeff t349u, t352u–t355u; supersedes "no stand-ins" of t342u).** The board plays its own pre-recorded lead-in, then the next recorded Elf King stand-in from `missed_update_standins` in the run of show, in THIS order: `clips/final/missed-update-1.mp3`, `-3`, `-2`, back to 1 (Jeff t355u). All three are FINAL (Jeff t357u). They play over the update bed like a live update. The rotation state (`missed_next`, `missed_last`) is kept in the helper state file, so a restart does not repeat back to back; missing files are skipped, and a stand-in never repeats back to back when another recorded one exists. With none recorded, the lead-in plays alone (logged `no missed-update stand-in is recorded yet`); nothing silent or placeholder plays live. The stand-ins are softer than the −16 LUFS live clips (about −21.5, −22.8 and −20.3 LUFS), like the sign-off and encore; no limiter or other audio tweaks (Jeff t357u). The DRY-RUN list still gives each live board `standin` = `clips/dryrun/live-update-inserted-here.mp3` (generic, espeak-ng), so a dry-run board with no live clip plays lead-in + that generic clip, unless `"DryRunSimulateMissed": true` in `helper/config.dryrun.json`, which exercises the stand-in path. Sim: `tools/sim_missed_standin.ps1 -MissScenario night|night-restart|night-no3|night-one|night-none|dry|dry-sim|dry-sim-none`. |
| Apple Music still reports Playing after the pause | The bed does **not** start (it never overlaps music); the board still plays. |
| Opener marker (`trigger`) never seen | After `OpenerMaxWaitMinutes` (12) from the moment music first played, spot 1 falls back to the normal first-spot rule (next song boundary). |
| Live clip fails its size/sha256 check | Deletes the bad download, never plays it, retries the next sync (it is logged up to 3 times). |
| Live clip from another night or a desk test | Ignored. Its `event_key` doesn't match `EventKey`. |
| Live clip older than `LiveMaxAgeMinutes` (25) | Skipped as stale standings. |
| A canned file is missing | Downloads it from GitHub at startup if possible. Otherwise skips the spot (logged). The live night list has no `fallback` keys (Jeff t342u). |
| Browser audio session can't be found or set (duck) | First the helper retries with official `svcl.exe` if `helper\vendor\svcl.exe` is installed (`Install-SoundVolumeView.bat`). If that is missing or also fails, that spot falls back to a full pause. The log says `falling back to a full pause for this spot`, plus a one-time dump with raw HRESULTs and device counts. Run `helper\List-AudioSessions.bat` while music plays and send the log or a screenshot. You can also set `AudioSessionMatch` in config.json to a regex from that dump. |
| Helper crashes mid-duck (window closed, power loss) | Next start reads `cache\duck-state.json`, sets the browser session back to the saved original volume, and deletes the file. |
| `Start-DeskTest.bat -ResetState` | Safe. The bat already passes `-ResetState`; a second one is stripped so PowerShell does not error. |

## Split live boards, update bed, opener marker (built Dec 6, 2026)

**Split live board.** **Since Jeff t342u the LIVE night list carries no `"standin"`/`"missing"`/`"fallback"` keys; only the generated dry-run list adds the generic stand-in.** A live item in the run of show can carry `"leadin"` (pre-recorded lead-in, SFX baked in), `"standin"` (dry run only:  (a generic Tyler Cruz clip played after the lead-in when no live clip is ready), `"missing"` (`standin`, the default, or `next-canned`) and `"bed"` (default `true` for live items). At that slot the helper:

1. Opens every part first (an unreadable file never strands a pause), fades Apple Music to silence (`PauseFadeLeadMs`, ending at the predicted song end), pauses it and **confirms it is not Playing** (re-checked up to 4 × 150 ms).
2. Starts the update bed (`helper/assets/update-bed.mp3`) on a second MediaPlayer at `Volume × 10^(UpdateBedGainDb/20)` = 0.85 × −22 dB ≈ **0.068**, fading in over `UpdateBedFadeInMs` (400 ms). The voice starts `UpdateBedLeadMs` (700 ms) after the bed (both set to the docs/run-of-show.md spec, Jeff t342u).
3. Plays the lead-in, then immediately (`LiveJoinGapMs` 0; the lead-in's own 0.40 s tail is the seam) the newest verified live clip for that slot from the manifest, or the stand-in. The bed runs continuously under both. If a board ever runs past 87.5 s the bed crossfades (250 ms) back to 0.15 s (the source does not loop cleanly).
4. **Dry run 5 (Jeff t193u, t194u), split live-update boards only:** on an early-start split board the bed starts **under the lead-in at the spot's early start**, while the outgoing song plays ducked (no bed-lead wait, so the pinned start is not pushed late), and runs continuously through the lead-in, the pause gap and the live middle / stand-in. At the end the music resumes at 0 and fades in over `PauseFadeInMs` (900 ms) while the bed fades out over the same 900 ms (crossfade). Otherwise (older path) the bed is stopped (`UpdateBedFadeOutMs` ≤ 150 ms) **before** Apple Music resumes, then resume + fade-in. Q / exit / errors stop the bed too.

The bed is only for split live-update boards (spot + live update: 3, 5, 7, 9, 11, 13, 14, OT2, OT4). Regular spots and stingers play over the playlist with no bed; beds baked into their own files (such as the spot 2 jiggle) are unchanged.

Plain live clips (no lead-in) also get the bed by default; `"bed": false` on an item turns it off. Finale, `next` jump-ins and canned spots never get the bed. In `DryRun` mode (music untouched) the bed is never started.

**Opener marker.** A run-of-show item with `"trigger": {"title": ..., "artist": ...}` makes spot 1 wait for that song (case-insensitive contains on title **and** artist). Pre-show songs are logged as "not the opener" and get nothing. With `"skip_next": {"hit_seconds": 23.0, "margin_seconds": 0.4}` the helper ducks over the song, presses Next (SMTC `TrySkipNextAsync`, Next media key fallback) at `skipAt = D − 23.0 + OpenerSkipLatencySeconds − margin` (D = the real clip length; 55.69 − 23.0 + 0 − 0.4 = **32.29 s** for the current spot 1), logs the measured title-change latency, and restores the music to 100 % instantly when the next song reaches 23.0 s or the clip ends, whichever is first (no 1.8 s fade-up). `OpenerSkipLatencySeconds` defaults to 0 until the desk value is known; note the documented formula adds the latency (a measured latency arguably should be subtracted), so calibrate from the logged "next song seen … after Next" line.

**Logs.** Times now carry milliseconds. New lines: `LIVE CLIP FIRST SEEN in manifest (via api|raw): slot 03 -> … | published hh:mm:ss | publish->seen N s`, `LIVE CLIP PLAYING: … (first seen hh:mm:ss, N min ago)`, `update bed ON/OFF`, `OPENER MARKER matched`, `OPENER SKIP`, `next song seen … after Next`, `OPENER RESTORE`, `NO LIVE CLIP … stand-in`, `Run of show complete … Autopilot stopping`.

## Dry run 1 (spots 1–3)

`helper/Start-DryRun.bat` → `config.dryrun.json` (real duck/pause/skip, `EventKey` **clb-dryrun-1**, `SyncIntervalSeconds` 20, `-ResetState`) → `helper/run-of-show.dryrun.json` (spot 1 opener on Nat King Cole with the mid-clip skip, spot 2 rule-two door ducked at the night cadence, spot 3 split live board; `stop_after_last_item`). The night list `helper/run-of-show.json` and `config.json` are unchanged. Runbook, fire times and the wake procedure: `docs/dryrun-1.md`. Simulation: `pwsh -NoProfile -File tools/sim_dryrun.ps1 -Scenario live|missing|nostandin|late|stale`.

## Dry run 2 changes (built Dec 7, 2026): Supabase live clips, early starts, telemetry

See **docs/dryrun-2.md** for the full procedure, the Supabase tables/policies and the timeline.

- **Live clips:** `LiveSource: supabase`. The helper polls `public.dj_live_clips` every `SyncIntervalSeconds` (20) with the public anon key (`SupabaseAnonKey`), takes the newest row per slot, checks the URL is under `LiveUrlPrefix` (`https://raw.githubusercontent.com/jtpenoyer/dj-santa/`), downloads it and verifies sha256. The GitHub manifest is the fallback: read every `GitHubManifestIntervalSeconds` (180), or every 60 s while Supabase fails. It still carries `final` and `next`. Logs show `LIVE CLIP FIRST SEEN … (via supabase) … publish->seen N s`. `tools/publish_live_clip.py` pushes, waits until raw serves the same sha256, then inserts the row.
- **Opener delay:** `trigger.after_seconds` (90): spot 1 fires after that much played time of the trigger song.
- **Early starts (approved by Jeff Dec 6, 5 s standard):** `EarlyStartEnabled`, `EarlyStartSeconds` (5), `TrackDurationsPath` (`track-durations.json`). Ducked spots, split-board lead-ins and stingers start about 5 s before the song ends, using played time counted from the detected track start. Unknown, unseen-start, paused or overrunning songs fall back to the song boundary. Split boards: `SplitLeadInEarly` (on by default) and `SplitPauseAt` **`before`** (default since dry run 5: music silent 0.8 s before the predicted song end, `SplitSilenceLeadSeconds`, raised from 0.3 after dry run 5, player paused at the song end; a detected earlier song change mutes and pauses at once), `songend` or `later` (old default; next song audible ducked until the lead-in end). During every spot/stinger, newly active browser/music audio sessions are adopted mid-spot (ducked to the current level, restored at spot end; log `new music session held mid-spot`).
- **Stingers (pinned Dec 7):** the run of show `stingers` list (`id`, `file`, `break {from, to}` or the older `track {title, artist}`, `before_end_seconds`, `mode`). Each plays once at its own song break (S-FN Faith Noel → Relient K, S-RR, S-AP AFROPIANO, S-AI, S-GR, S-BS, S-JB), does not count as a spot, never shares a break with a spot, and is skipped with one log line if the file is missing (all are placeholders; only the files that exist play).
- **Santa handoff S-SH (Jeff pt229u, Dec 11):** a stinger may be pinned to a pre-show song. While spot 1 waits for the opener marker, the helper checks for a due stinger whenever a song other than the opener song is playing, so S-SH fires about `before_end_seconds` (10.5) before Somewhere in My Memory ends. It fires once (`stinger:S-SH` in `consumed`). A stinger can set its own `"duck_level"` (0.05-1.0) to duck the music to a different depth than `DuckLevel` (S-SH uses 0.28; standard 0.40).
- **Telemetry:** `TelemetryEnabled`, `TelemetryTable` (`dj_helper_events`), `HeartbeatSeconds` (60). Rows are sent fire-and-forget from a background runspace. Read them on the box with `python3 tools/live_update.py events --event-key <key>`. Compute anchored wakes with `wake-time` or `wait-until --anchor … --after/--before-end …`, or from a slot's pinned break with `--pin-slot NN` (`--ros` picks the run-of-show file; see docs/dryrun-2.md).

## Files and naming

```text
helper/
  Start-DJSanta.bat          the night: runs DJSanta.ps1 (STA, ExecutionPolicy Bypass)
  DJSanta.ps1                the autopilot
  DjBrowserVolume.cs         Core Audio per-app volume (compiled at start by Add-Type)
  List-AudioSessions.bat     diagnostic: list every session + HRESULT/device-count trace
  List-AudioSessions.ps1     (run while music plays; writes helper\logs\audio-sessions-*.txt)
  Install-SoundVolumeView.bat  optional: official NirSoft svcl.exe (SHA256-checked) fallback
  vendor\README.md            pinned download URL and SHA256 for svcl.exe
  config.json                settings for the night (EventKey clb-2026-12-18)
  run-of-show.json           ordered spots, finale, spares, and each item's mode
  Start-DeskTest.bat         desk test: config.desktest.json, DryRun, local fake live clips
  config.desktest.json       N=1, no min gap, PinnedBreaks false (any playlist), EventKey desk-test, LiveSource local
  Add-TestLiveClip.ps1/.bat  fake a live clip for the desk test (no GitHub, no credits)
  Play-TestClip.bat/.ps1     Discord audio-path check
  cache/                     (git-ignored) manifest copy, state-<EventKey>.json,
                             duck-state.json (original volume, if a duck is in flight),
                             live/<EventKey>/<slot>-<stamp>.mp3 verified downloads,
                             canned/ copies of any canned file fetched from GitHub
  logs/                      (git-ignored) autopilot-YYYYMMDD-HHMMSS.log, one per run
  desktest-live/             (git-ignored) desk-test manifest + fake live clips
clips/show/                  canned spots for the night (pre-loaded with the repo)
  01-welcome-booth-lockout.mp3   02-intro-locked-door.mp3   04-intro-door-code.mp3
  06-evergreen-rudolph.mp3       08-intro-memo.mp3          10-evergreen-maverick.mp3
  12-evergreen-pattern-full.mp3  15-signoff.mp3
  OT1-overtime-candy-canes.mp3   OT3-overtime-framed.mp3
  spare-01-intro-classic.mp3  spare-02-evergreen-snowmen.mp3  spare-03-intro-cookies.mp3
live/<event_key>/<slot>-<YYYYMMDDTHHMMSSZ>.mp3   live clips, written by tools/publish_live_clip.py
manifest.json                canned clip catalog ("clips") + live list ("live", "event_key", "final")
tools/publish_live_clip.py    box side: add a finished live MP3, commit, push
tools/sim_autopilot.ps1       clock-and-player simulation of the helper (no Windows audio)
```

Canned names are `<spot id>-<type>-<slug>.mp3`. **None of the new `clips/show/` files are recorded yet**, because they wait for Jeff's script approval (DS-4). Until they exist, `run-of-show.json` points spots 01, 02, 04, 06 and the sign-off at the current clips as stand-ins (`fallback`). Spots 08, 10, 12, OT1 and OT3 have no stand-in, so they're skipped. Spot 06 just needs `clips/evergreen-rudolph.mp3` copied to its show name, since that clip is kept as is.

Live clip names must start with `<slot>-` and sit under the event key. The helper rejects anything else.

## Manifest schema (live clips)

`manifest.json` at the repo root, fetched every 60 s:

```json
{
  "updated": "2026-12-18T19:12:03Z",
  "event_key": "clb-2026-12-18",
  "final": false,
  "live": [
    {
      "slot": "03",
      "event_key": "clb-2026-12-18",
      "file": "live/clb-2026-12-18/03-20261218T191203Z.mp3",
      "url": "https://raw.githubusercontent.com/jtpenoyer/dj-santa/main/live/clb-2026-12-18/03-20261218T191203Z.mp3",
      "size": 287808,
      "sha256": "a75e64a9f0d478d2958650c03fbcfe175fc5d0ac5e3761a0af50f607bb459856",
      "created_at": "2026-12-18T19:12:03Z",
      "final": false,
      "example": false,
      "mode": "pause",
      "duration": 14.2,
      "text": "Lead-in... Last I checked, ... Hit it!"
    }
  ],
  "clips": [ "... canned catalog, ignored by the autopilot ..." ]
}
```

| Field | Required | Meaning |
| --- | --- | --- |
| `slot` | yes | `03`, `05`, `07`, `09`, `11`, `13`, `14`, `OT2`, `OT4`, extra overtime `OT5`+, `next` (podium jump-in: plays at the next gap), or `15` (final tease) |
| `event_key` | yes | Must equal the helper's `EventKey` (`clb-2026-12-18` on the night). Anything else is never played. |
| `file` | yes* | Repo path `live/<event_key>/<slot>-<stamp>.mp3`. The file name must start with `<slot>-`. |
| `url` | no | Absolute download URL. If missing, the helper downloads `file` through the GitHub API, falling back to raw. |
| `size` | yes** | Bytes. Must match exactly. |
| `sha256` | yes** | Lowercase hex. Must match exactly. |
| `created_at` | yes | UTC ISO-8601. Newest wins. Clips older than the last played live clip are superseded. |
| `final` | no | `true` on the game-over clip. Same effect as the top-level `final`. |
| `example` | no | `true` = made-up demo standings. Played only when `AllowExampleLeaderboard` is true. |
| `mode` | no | `duck` or `pause`. Overrides the run-of-show default for this clip. Live clips default to pause. |
| top-level `final` | no | Game over (3rd bingo): prefix + 3rd-bingo tail, then the awards jump, at the next song boundary. Ignored if top-level `event_key` is a different night. |

\* `file` or `url`. \*\* at least one of `size`/`sha256`; the publisher always writes both.

## Bingo tails (built Dec 15, 2026, Jeff t324u)

The night-of clips for the 1st and 3rd bingo are only the live **prefix** (ending with the team name). The helper plays the prefix, waits `join_ms` (400 ms), then plays the matching pre-recorded tail:

- **1st bingo:** the **first** slot `next` clip (podium jump-in) → prefix + 400 ms + `clips/final/bingo-1st-tail.mp3`. Later slot `next` clips (2nd bingo, all live) get no tail.
- **3rd bingo:** the final clip (slot 15, final flag) → prefix + 400 ms + `clips/final/bingo-3rd-tail.mp3`, then the automatic jump to the awards (Santa Tell Me). The chimney reaction and sign-off wait for the closing song.
- Files and join: `bingo_tails` in `helper\run-of-show.json`. A missing tail: the prefix plays alone, log `BINGO TAIL missing`. Splice log: `bingo splice: 400 ms join before the tail`.
- Publish only the live part; never splice a tail into the published MP3. Don't publish an unverified claim as slot `next` before the 1st bingo (it would get the 1st-bingo tail).
- Night-of texts and steps: `tools/bingo_templates.json`. Simulation: `tools/sim_bingo_tails.ps1 [-Case third] [-NoTails]`.

## Awards, closing and encore (built Dec 15, 2026, Jeff t330u: no hotkeys)

"There can't be any hotkey. The helper just needs to run through all 13.5 minutes and then run the finale."

1. **Game over.** The 3rd-bingo final clip plays as prefix + 400 ms + `clips/final/bingo-3rd-tail.mp3`. No chimney reaction, sign-off or Santa clip here.
   **Pair catch-up (Jeff t357u).** If the 3rd bingo lands before the spot 14 + S-JB pair has played, the awards jump waits: at the next cyberpunk Carol (`Carol Of The Bells` by Music Now) into the Sugar Plum Fairy break, spot 14's pre-recorded lead-in plays alone, ducked into Lindsey Stirling's Sugar Plum Fairy (no live board and no missed-update stand-in, because the game is over). Then S-JB plays 5 s before the Sugar Plum Fairy ends (before-end + fades, about 5.9 s left), ducked into Jingle Bell Rock (Deep House). Only then comes the awards jump. If spot 14 played but S-JB did not, only S-JB is owed. If the pair already played, nothing changes. Safety: if the awards songs (slot 36 or later) are reached, or 40 minutes pass, before the pair, the helper jumps anyway (logged). Logs: `3RD BINGO before the spot 14 + S-JB pair ...`, `PAIR AFTER 3RD BINGO: spot 14 lead-in only ...`, `PAIR AFTER 3RD BINGO done (...)`. In the dry run, once the 3rd bingo has played, `stop_after_last_item` no longer stops the autopilot until the encore, so the awards and finale follow.
2. **Awards jump.** Right after the tail (or after the pair catch-up), the helper mutes Apple Music, presses Next until **Santa Tell Me** by Ariana Grande (title AND artist; cap `jump_max_skips`, 40), resumes it if paused, and unmutes. Log: `AWARDS JUMP: reached ...`.
3. **Awards block.** Santa Tell Me, Feliz Navidad, Mele Kalikimaka and Pass Me A Pint play straight through, then Santa Baby. No spots, live clips, spares or beds.
4. **Santa cue (Jeff t336u).** When **Santa Baby** by Galactic Groove (slot 40) is playing and the song clock reaches `awards.santa_cue.at_seconds` (69 s = 1:09; the track clock from the detected start, or the player timeline when reported), the helper ducks the music slightly to `duck_level` (0.47; spots duck to 0.40), plays `santa_file` (`clips/final/santa-chimney.mp3`, Jeff's Santa v4 clip with a distance effect, FINAL Jeff t349u), waits `gap_ms` (400 ms), and plays the chimney reaction (`finale.reaction`) with the music still ducked. The music stays ducked afterwards. If Santa Baby ends before the cue fired, the sequence runs at the next boundary instead. Logs: `SANTA CUE armed`, `SANTA CUE: 69.x s into Santa Baby`.
5. **Sincere sign-off (Jeff t336u/t338u; crossfades Jeff t349u).** **Crossfade 1:** `reaction_overlap_ms` (400 ms) before the chimney reaction ends, the goodbye bed starts fading in (smoothstep, over `santa_to_bed_ms` 3500 ms) while the ducked Santa Baby (47%) fades out over the same time; Santa Baby is paused once silent, then muted Next presses advance to Josh Garrels's Silent Night under the sign-off. The sincere sign-off starts `signoff_start_into_crossfade_ms` (1500 ms) into crossfade 1, so Elf King's voice spans the crossfade. The helper plays `finale.signoff` (`clips/final/signoff-sincere.mp3`, Jeff's recording, FINAL t338u; no fallback, Jeff t342u). The goodbye bed (`finale.goodbye_bed` = `helper/assets/goodbye-bed.mp3`, Jeff's separate softer goodbye bed, gain `finale.goodbye_bed_gain_db`, **−17** since Jeff t349u, was −22) plays under it. **Crossfade 2:** `silent_night_crossfade_before_signoff_end_ms` (5500 ms) before the sign-off ends, Silent Night resumes at volume 0 and ramps up over `bed_to_silent_night_ms` (4000 ms) while the goodbye bed fades out, so the last lines of the sign-off play over the overlap. `finale.crossfade.enabled = false` restores the old hard sequence. Settings: `finale.crossfade` in the run-of-show files. If the file were missing the sign-off plays over the paused music (logged). Then the helper presses Next while muted until **Silent Night** by Josh Garrels (title AND artist) and resumes it, so Silent Night plays normally. The old "pause at the start of Garrels and play the sign-off there" trigger is removed, so the sign-off cannot play twice.
6. **Encore (Jeff t341u).** When **Hosanna** by Josh Garrels ends (it stops, or the next item starts), the helper plays `finale.encore` (`clips/final/encore.mp3`, Jeff's recording, FINAL t341u) once, over the update bed (−22 dB) only if the update bed is enabled and Apple Music is confirmed stopped (Jeff t349u: the bed fades in over `encore_bed_fade_in_ms` 2500 ms, and out over `encore_bed_fade_out_ms` 3000 ms after the encore); then the autopilot stops. If Apple Music is playing after the encore it is paused again, so it stays stopped.
- Settings: the `awards` block (including `santa_cue`) and `finale.santa_clip`, `finale.reaction`, `finale.signoff`, `finale.encore`, `finale.goodbye_bed`, `finale.goodbye_bed_gain_db` in `helper\run-of-show.json`.
- **Keys:** the helper reads only **Q** (quit). No awards or finale hotkey is bound.
- Simulation: `tools/sim_awards_finale.ps1 [-Case third|afterpair] [-Encore] [-GoodbyeBed] [-DryRunList]` (third-bingo path end to end; `-Encore` swaps in a dummy encore, `-GoodbyeBed` adds a dummy goodbye bed). `-Case third` (default) is a 3rd bingo before the pair, so it checks the pair catch-up: tail → spot 14 lead-in → S-JB → awards → Santa cue at 69 s. `-Case afterpair` is a 3rd bingo after the pair (nothing changes). `-DryRunList` runs the dry-run list.
- **Beds (Jeff t342u):** there is exactly ONE music bed, `helper/assets/update-bed.mp3` (built earlier: `Start-UpdateBed`, live boards, paused talk, SN bit, encore when Apple Music is stopped), and ONE separate goodbye bed, `helper/assets/goodbye-bed.mp3` (Jeff's file from `/workspace/dj-santa-work/audio/`, copied into the repo), used ONLY under the sincere sign-off (`Start-GoodbyeBed`, built Dec 15). Both use −22 dB, fade-in 400 ms, voice delay 700 ms, fade-out 120 ms, the loop crossfade engine (0.15 to 87.5 s, 250 ms), are stopped before Apple Music resumes, and are killed on Q, an error or exit.

## Publishing a live clip (box side)

```bash
tools/publish_live_clip.py out/board-07.mp3 --slot 07 --text "..."
tools/publish_live_clip.py out/first-bingo.mp3 --slot next          # podium jump-in
tools/publish_live_clip.py out/bit.mp3 --slot 06 --mode duck         # rare: a live bit that talks over the intro
tools/publish_live_clip.py out/final.mp3 --slot 15 --final          # game over
tools/publish_live_clip.py out/x.mp3 --slot 03 --no-commit          # files only, no git
```

The script copies the MP3 to `live/<event_key>/<slot>-<UTC stamp>.mp3` and writes `size`, `sha256`, `created_at` and `duration` into `manifest.json`. A new event key resets `final`. Then it runs `git commit --only` on just those two paths (other dirty files are left alone) and pushes, with `pull --rebase` and up to 3 tries. It never calls ElevenLabs or any TTS: generate the MP3 first with `tools/generate_clip.py ... --no-manifest` (so the live line does not also land in the canned `clips` catalog), then publish it.

## Timing contract (box side)

- **The helper polls every 60 s** (`SyncIntervalSeconds`). It reads `manifest.json` through the GitHub contents API, with an ETag so unchanged polls return 304, and that API caches for up to 60 s. Worst case from `git push` to a verified clip on the PC is **about 2 minutes**.
- **Push each live clip at least 2 minutes before its expected slot; aim for 3.** If GitHub's API rate-limits the PC (60 requests/hour unauthenticated), the helper falls back to `raw.githubusercontent.com` for 10 minutes. That CDN caches `manifest.json` for **up to 5 minutes**, and the query-string cache-buster does not get around it (checked: `x-cache: HIT`). So in fallback, the worst case is about 6 minutes.
- **Expected slot times are approximate.** Spots are song-driven, every 5 to 10 min (about 6 to 7.5 min with typical songs), so live slots land about every 12 to 15 min. Spot k ≈ start + (k-1) × 6-7.5 min. The box cannot see the helper's progress. Label each standings clip with the next nominal live slot and publish on a ~12-minute rhythm. Newest-wins absorbs drift: if the helper is behind, the newer clip replaces the older one; if it's ahead, the held slot gets the clip at the next gap.
- **A late clip is not lost.** It plays at the next gap (6 to 10 min later), unless a newer clip supersedes it or it passes 25 minutes old.
- **Podium jump-ins** (`--slot next`) play at the next gap after they sync: within about 2 min plus up to 10 min to the next boundary.
- **Game over:** publish **one** clip with `--slot 15 --final` that contains the 3rd-place line and the final-standings tease. The helper plays only the newest final clip, then the 3rd-bingo tail, then jumps to the awards; the closing finale comes later (Jeff t330u). An unplayed `next` clip is dropped when the final arrives. The game-over clip plays at the next song boundary (at least 30 s after the previous spot, and at most 4 min of waiting for a boundary).
- Standings wording rules stay the same: "last I checked", never declare a winner, finals "pending North Pole review".

## Desk test (about 40 min)

Use a **short test playlist** (4 to 6 songs, or skip tracks by hand) in the same browser you'll use on the night. `Start-DeskTest.bat` already starts from spot 1; you do **not** need to pass `-ResetState` (if you do, the extra flag is ignored and it will not error).

1. **Audio path.** Run `helper\Play-TestClip.bat` while sharing the entire screen with sound in Discord. Someone in the channel should hear the DJ.
2. **DryRun, N=1.** Run `helper\Add-TestLiveClip.bat -Reset`, then `helper\Start-DeskTest.bat`, and start the playlist.
   - The log shows `Media session API ready`, `Core Audio per-app volume ready`, and `Now watching: <song>`.
   - The welcome (a canned spot, mode=duck) plays as the playlist starts, or at the first song change. In DryRun the log says `would duck the browser to 40%` and the music is **not** changed.
   - From then on there's a spot at every song change. Because Apple Music web has no timeline, the log will say `SPOT (song boundary):` (not `end of track`).
3. **Duck test (canned, live mode).** Quit (Q) and run `Start-DeskTest.bat -Live`. Do **not** add a live clip yet, so the first few spots stay canned.
   - At the welcome / next canned spot the log should say `holding browser volume: msedge|chrome|firefox ...` then `fade down to 40% over 700 ms`.
   - The song should keep playing, quieter, under the voice, then swell back to full volume after the clip (`fade up to original over 1800 ms`, then `restored the original browser volume`).
   - The log should say **why** the session was picked, for example `because process name 'chrome' matched` or `because session identifier contains 'chrome.exe'` or `because display name 'Google Chrome'`.
   - If instead you see `falling back to a full pause for this spot`, run `helper\List-AudioSessions.bat` while the music is still playing and send a screenshot or `helper\logs\audio-sessions-*.txt` (it now starts with a HRESULT + device-count trace). Optionally run `helper\Install-SoundVolumeView.bat` once so the next duck can use `svcl.exe /SetVolume "chrome.exe"` if COM still misses the session.
4. **Pause test (live clip).** In a second window run `Add-TestLiveClip.bat 03`. At the next song change the log should say `mode=pause`, the music should stop completely for the clip, then come back with a short fade-in (`fade in after resume`).
5. **Crash-restore check.** During a later **canned** (duck) spot — while the music is still quiet, mid-clip — close the helper window with the X (don't press Q). The music should stay ducked. Start `Start-DeskTest.bat -Live` again. Within a second the log should say `Restored browser volume after an interrupted duck` and the music should return to full volume. (Pressing Q instead of the X restores volume before exit; that's fine, but it isn't this test.)
6. **Bad clip is rejected.** In PowerShell from `helper`, run `.\Add-TestLiveClip.ps1 -Slot 05 -BadHash`. The log shows `FAILED verification`, and that clip is never played.
7. **Final flag.** Run `Add-TestLiveClip.bat 15 -Final`. The log shows `FINAL flag is set`, and at the next song change the helper **pauses**, plays the fake final clip then the sign-off, fades the music back in, and logs `Finale done. Autopilot stopping; the music keeps playing.`
8. **Send the log** from `helper\logs\` (the newest file) to the box.

**Before the night:** set `"DryRun": false` in `helper\config.json` (or use `Start-DJSanta.bat -Live`) and keep `"AllowExampleLeaderboard": false` and `"EventKey": "clb-2026-12-18"`. Delete `helper\cache\state-clb-2026-12-18.json` if a rehearsal used the real event key. Set Windows to never sleep or lock while plugged in, and pull the latest repo so `clips/show/` is current.

## Known limits

- **Apple Music web does not report song position** (confirmed on Jeff's desk test). Spots fire right after the next song starts, which is what we want for talking over the intro. Title changes are the boundary signal. If consecutive tracks show the same or a generic title, the stuck-title fallback (elapsed time) takes over after 8 min.
- **Ducking is the same control as Chrome's slider in the Windows Volume Mixer.** Jeff confirmed that slider ducks Apple Music in Chrome. A 0d8ee59 desk test still listed **zero** Core Audio sessions while Chrome was audibly playing, because the COM interop used widely circulated typo IIDs for `IAudioSessionControl` and `IAudioSessionControl2`. `GetSession` then QueryInterface-failed with E_NOINTERFACE on every session, and swallowed errors looked like "0 sessions". The IIDs are now the official Windows SDK / NAudio values (`F4B1A599-7266-4319-A8CA-E70ACB11E8CD` and `bfb7ff88-7239-4fc9-8fa2-07c950be9c6d`), every HRESULT is logged, and `helper\Install-SoundVolumeView.bat` can install official `svcl.exe` as a secondary ducking backend.
- Ducking changes the **per-app** volume of that session (the same slider as in the Volume Mixer), not the system volume. A crash-restore looks the session up again across every device; if the tab was closed, you may need to nudge Chrome's slider once by hand.
- The media-key fallback toggles play/pause blindly. It is only used when the session API fails, and in that mode the helper can't tell whether music was playing.
- Live clip timing depends on GitHub: about 2 min worst case through the API, about 6 min in the raw fallback.
- If the PC sleeps, locks with media suspended, or loses Discord's screen share, the helper can't fix it.

## Beds, no placeholders on the live night, generic dry-run clip (Dec 15, 2026, Jeff t342u)

- **Beds:** one update bed `helper/assets/update-bed.mp3` for every bed use (live boards, paused talk, SN bit, encore); one separate goodbye bed `helper/assets/goodbye-bed.mp3` only under the sincere sign-off. Timings now match the spec: gain −22 dB, fade-in 400 ms (was 450), voice delay 700 ms (was 500), fade-out 120 ms, loop 0.15–87.5 s with a 250 ms crossfade.
- **Live night list:** removed `standin` + `missing` from live boards 03, 05, 07, 09, 11, 13, 14, OT2, OT4 (all `clips/evergreen-snowmen.mp3`); removed canned `fallback` on 02 (`clips/intro-classic.mp3`), 04 (`clips/intro-cookies.mp3`), 06 (`clips/evergreen-rudolph.mp3`); removed `finale.signoff.fallback` (`clips/signoff.mp3`) and the three spare `fallback` keys. No live clip on the night: the board's own lead-in plays alone (spot 14 still precedes S-JB); no substitute audio.
- **Dry-run list:** every live board gets `standin` = `clips/dryrun/live-update-inserted-here.mp3` ("Live update inserted here.", espeak-ng, 0 credits).

## Track lengths confirmed; sub-second overruns (Dec 15, 2026, Jeff t343u)

- `helper/track-durations.json`: slots 10 (AFROPIANO Santa Claus Is Comin to Town 3:36), 15 (Basshunter Jingle Bells 2:45), 20 (Music Now trap You're A Mean One Mr. Grinch! 1:59) and 26 (Music Now trap Here Comes Santa Claus 2:26) set `confirmed: true` (Jeff t343u). All 48 tracks are now confirmed.
- **Overrun tolerance:** Apple Music sometimes plays a track a split second longer than listed. Early starts (5 s before the end) are timed from the listed length, so a longer real track only makes the cue land slightly earlier than 5 s before the real end; it never lands late or after the song change. The track clock stays valid until `TrackOverrunSeconds` (3.0 s) past the listed length, so a sub-second overrun does not trip the boundary fallback. The Santa Baby 1:09 cue is counted from the song start, not the end, so the song length and any overrun do not affect it; if Santa Baby ever ended before the cue, the sequence runs at the next boundary (logged).

## Dry-run finale test (Dec 15, 2026, Jeff t346u)

**Why the finale did not play when Jeff jumped to Santa Baby in the dry run (4ef9c11):**
- The awards/closing stage only runs after the 3rd bingo: `Step-Awards` returns immediately unless `GameOverDone` is set (`helper/DJSanta.ps1` line 4180 at 4ef9c11), and the loop only calls it when `GameOverDone` (line 4416). `GameOverDone` is set only when the 3rd-bingo game-over spot plays (lines 2671, 3346), which needs the final live clip (slot 15 / `--final`). A manual jump to Santa Baby never sets it.
- The dry-run list has `stop_after_last_item: true`. Setting the start song to Santa Baby marks every dry-run item and stinger as skipped (pinned before the start song), so `Test-StopAfterLast` logs "Run of show complete (0 spot(s) played ...)" and the autopilot stops as soon as Santa Baby starts (reproduced in the sim).
- The dry-run list itself does contain the `awards` and `finale` blocks (copied by `tools/build_dryrun_list.py`), so the missing blocks were not the cause. No forward-only/expected-slot check rejected the jump.

**Fix:** new `Initialize-DryRunFinale` (runs after `Initialize-StartSong`). It arms the awards/closing stage from the start (`GameOverDone = true`, no awards jump) only when the helper runs the dry-run list (`RunOfShowPath` = `run-of-show.dryrun.json`) and either `"DryRunFinale": true` or the start song is an awards song (Santa Tell Me, slot 36, through Santa Baby, slot 40). In that mode `Test-StopAfterLast` does nothing, so the dry run no longer stops after the Santa cue; the run ends after the encore. On the night list `DryRunFinale` is ignored (logged). The default dry run is unchanged and still ends after S-JB.

**Jeff's settings for a finale-only dry run** (`helper/config.dryrun.json`):
- `"DryRunStartTitle": "Santa Baby"`, `"DryRunStartArtist": "Galactic Groove"` (this alone arms the finale test), or `"DryRunFinale": true` with the start-song keys blank and Apple Music started on (or jumped to) Santa Baby.
- Start `Start-DryRun.bat` first, then play Santa Baby from its start. Santa breaks in at about 1:09, then the reaction, the sign-off over the goodbye bed, the advance to Garrels's Silent Night, and the encore after Hosanna; then the autopilot stops.
- Sim: `tools/sim_dryrun_finale.ps1 -FinScenario start|flag|jump|tellme|off|night`.

## Missed-update stand-ins, finale crossfades and the pair catch-up (Dec 16, 2026, Jeff t349u–t366u)

- **Goodbye bed −17 dB** (`finale.goodbye_bed_gain_db`). Measured: sign-off −23.1 LUFS integrated; under the sign-off the bed at −17 averages −32.7 LUFS against the voice at −22.8, a mean margin of about 9.8 LU (its loudest 3 s is −28.3), so the voice stays clearly on top.
- **Finale crossfades** (see step 5 above). Measured in the dry-run finale sim, seconds from the Santa Baby start: 69.0 Santa cue; 70.2 Santa starts, 82.8 Santa ends; 83.2 reaction starts; 92.5 crossfade 1 starts (goodbye bed fades in, ducked Santa Baby fades out) and 92.7 the reaction ends; 94.0 sign-off starts; 96.3 Santa Baby paused; 96.4–97.1 advance to Silent Night; 126.4 crossfade 2 (Silent Night resumes at 0, 32.4 s into the sign-off); 130.6 bed out and Silent Night full; 131.8 sign-off ends.
- **Missed-update stand-ins**: see the table above.
- **Pair catch-up after an early 3rd bingo** (Jeff t357u): see step 1 above.
- **Dry-run test of the pair catch-up:** run the full dry run (`Start-DryRun.bat`) from the start as usual. Before the cyberpunk Carol ends on its first pass in the final segment, publish a final test clip for the dry-run event key: `python3 tools/publish_live_clip.py <sample.mp3> --slot 15 --final --event-key clb-dryrun-5`. The 3rd-bingo prefix + tail plays at the end of that song; then the pair plays at its breaks (spot 14 lead-in only, then S-JB), then the awards jump, the Santa cue at 1:09 of Santa Baby and the finale. Sim: `tools/sim_awards_finale.ps1 -Case third -DryRunList`.
