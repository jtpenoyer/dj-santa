# DJ Elf King autopilot

Jeff is in a car playing bingo for the whole event, so the Windows helper runs the show on its own: about 1 to 1.5 hours plus overtime, with nobody at the keyboard. This page covers how it behaves, the files and naming, the live-clip manifest, the timing contract for the box that publishes live clips, and a desk test to run this week.

## How it behaves

1. **Start.** Double-click `helper\Start-DJSanta.bat` (with `"DryRun": false` in `helper\config.json`, or run `Start-DJSanta.bat -Live`), then start the Apple Music playlist in the browser. Share the **entire screen with sound** in Discord.
2. **Welcome.** If the helper sees the playlist start (the first time music plays near the top of a song), it plays spot 1 right away. If you start the helper in the middle of a song, the welcome waits for the next song change, or at most `FirstSpotMaxWaitMinutes` (4 min).
3. **Song-boundary timing.** The helper polls the Windows media session for the browser (title, artist, playing/paused, and the timeline if the site reports one) every 0.5 s. A spot is due when **N songs** (`SongsBetweenSpots`, default 2) have finished **and** at least `MinGapMinutes` (5) have passed, or when `MaxGapMinutes` (10) has passed whatever the song count.
   - If the browser reports song position, the helper pauses about 1 s before the song ends, so the next song doesn't bleed in. Otherwise it fires on the track change, so a fraction of a second of the next song may play before the pause.
   - Once a spot is due because the max gap ran out, the helper waits up to `MaxBoundaryWaitSeconds` (4 min) for a song change, then plays the spot mid-song rather than go longer.
4. **Each spot:** pause the browser session, play the MP3(s) through the default Windows output, then resume. Resuming is checked once: if the session still says Paused, it retries. If the session API refuses, it falls back to the Play/Pause media key.
5. **Order.** The spots follow `helper\run-of-show.json`, which mirrors `docs/run-of-show.md`: spots 01 to 14, then OT1 to OT4. The finale (live slot 15 plus the sign-off) is triggered by the final flag, not by position.
6. **Live slots** (03, 05, 07, 09, 11, 13, 14, OT2, OT4) play the newest verified live clip. **If none is ready, the helper plays the next canned spot instead and holds the live slot** for the next gap. A held slot doesn't block anything, and the music never stops for it.
7. **Newest live clip wins.** At a live slot it plays the newest eligible clip and marks every live slot up to that clip's slot as done. Older clips, and clips for slots that have already passed, are skipped. A clip with slot `next` (a podium jump-in) plays at the very next gap, whatever was next.
8. **Final.** When the manifest has `"final": true` (or a live entry has `"final": true`), the helper plays at the next song boundary: the newest final/slot-15 live clip, then the sign-off, in one pause. Then it resumes the music and stops itself. The music keeps playing.
9. **Run out of canned spots before the game ends?** Every gap plays the newest unplayed live clip if there is one (OT5, OT6...). Otherwise it plays a spare (`spares` in run-of-show.json: intro-classic, evergreen-snowmen, intro-cookies), round-robin, never the same file twice in a row. If the box keeps an OT board coming every ~12 min, the night alternates live boards and spares, as run-of-show.md describes.
10. **Never dead air, never a crash.** Every loop iteration is wrapped in a try/catch. A broken clip is logged and skipped. A failed sync keeps whatever is already verified.
11. **Quit:** press **Q** in the helper window. No other keys. (The jump hotkeys and kill switch are gone.)
12. **Crash or restart:** progress is saved after every spot to `helper\cache\state-<EventKey>.json`, so a restart within 6 hours continues where it left off (the next spot follows the usual N-songs / min-gap rule). Use `-ResetState` to start over from spot 1.

### Edge cases

| Situation | What the helper does |
| --- | --- |
| Music is already paused when a spot is due | Waits `PausedGraceSeconds` (90 s). If it's still paused, plays the spot without touching the player (it never un-pauses music it didn't pause). |
| No browser media session (tab closed, wrong browser) | Logs it. Once the max gap passes, plays the spot (there's no music to pause). |
| Media session API unavailable (old Windows, WinRT error) | **Time-only mode:** spots every N × `AssumedSongMinutes` (clamped to min/max gap), paused and resumed with the Play/Pause media key. Start the music **before** the helper in this mode. |
| Track changes stop arriving (title stuck, untitled tracks, ads) | After `TrackStuckMinutes` (8) with no change while playing, it counts elapsed time as songs (`AssumedSongMinutes` = 3.5) and plays spots without waiting for a boundary, until a real track change shows up. |
| The same song repeats | Detected through the timeline (position jumps back to 0), when the site reports one. |
| Sync fails (Wi-Fi drop) | Keeps the clips it has already verified, retries every 60 s, and canned spots continue. |
| Live clip fails its size/sha256 check | Deletes the bad download, never plays it, retries the next sync (it is logged up to 3 times). |
| Live clip from another night or a desk test | Ignored. Its `event_key` doesn't match `EventKey`. |
| Live clip older than `LiveMaxAgeMinutes` (25) | Skipped as stale standings. |
| A canned file is missing | Downloads it from GitHub at startup if possible. Otherwise uses the stand-in in `fallback`, otherwise skips the spot (logged). |

## Files and naming

```text
helper/
  Start-DJSanta.bat          the night: runs DJSanta.ps1 (STA, ExecutionPolicy Bypass)
  DJSanta.ps1                the autopilot
  config.json                settings for the night (EventKey clb-2026-12-18)
  run-of-show.json           ordered spots, finale, spares (mirrors docs/run-of-show.md)
  Start-DeskTest.bat         desk test: config.desktest.json, DryRun, local fake live clips
  config.desktest.json       N=1, no min gap, EventKey desk-test, LiveSource local
  Add-TestLiveClip.ps1/.bat  fake a live clip for the desk test (no GitHub, no credits)
  Play-TestClip.bat/.ps1     Discord audio-path check
  cache/                     (git-ignored) manifest copy, state-<EventKey>.json,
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
| top-level `final` | no | Game over: finale at the next song boundary. Ignored if top-level `event_key` is a different night. |

\* `file` or `url`. \*\* at least one of `size`/`sha256`; the publisher always writes both.

## Publishing a live clip (box side)

```bash
tools/publish_live_clip.py out/board-07.mp3 --slot 07 --text "..."
tools/publish_live_clip.py out/first-bingo.mp3 --slot next          # podium jump-in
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
- **Game over:** publish **one** clip with `--slot 15 --final` that contains the 3rd-place line and the final-standings tease. The finale plays only the newest final clip, then the sign-off. An unplayed `next` clip is dropped when the final arrives. The finale plays at the next song boundary (at least 30 s after the previous spot, and at most 4 min of waiting for a boundary).
- Standings wording rules stay the same: "last I checked", never declare a winner, finals "pending North Pole review".

## Desk test (this week, about 30 min)

Use a **short test playlist** (4 to 6 songs, or skip tracks by hand) in the same browser you'll use on the night.

1. **Audio path.** Run `helper\Play-TestClip.bat` while sharing the entire screen with sound in Discord. Someone in the channel should hear the DJ.
2. **DryRun, N=1.** Run `helper\Add-TestLiveClip.bat -Reset`, then `helper\Start-DeskTest.bat`, and start the playlist.
   - The log shows `Media session API ready` and `Now watching: <song>`.
   - The welcome plays as the playlist starts, or at the first song change.
   - From then on there's a spot at every song change (DryRun: the music keeps playing under it).
   - **Tell the box** whether the log ever says `end of track, 0.Xs left` (the browser reports song position, so the pause is clean) or only `song boundary` (no position, so expect a split-second bleed).
3. **Live pause/resume.** Quit (Q) and run `Start-DeskTest.bat -Live`. Each spot should pause the music, play, then resume. If it ever stays paused, send the log.
4. **Missing-live-clip fallback.** Without adding any live clips, let it reach spot 03. The log should say `Live slot 03 has no clip yet; holding it and playing the next canned spot`, and spot 04 plays. Now run `Add-TestLiveClip.bat 03`. Within about 20 s you'll see `Live clip ready: slot 03`, and the next song change plays it (it's the made-up example clip).
5. **Bad clip is rejected.** In PowerShell from `helper`, run `.\Add-TestLiveClip.ps1 -Slot 05 -BadHash`. The log shows `FAILED verification`, and that clip is never played.
6. **Final flag.** Run `Add-TestLiveClip.bat 15 -Final`. The log shows `FINAL flag is set`, and at the next song change you hear the fake final clip, then the sign-off, then `Finale done. Autopilot stopping; the music keeps playing.` The music should still be playing.
7. **No session.** Optional: start the desk test again and close the Apple Music tab mid-song. The helper should log it and keep running.
8. **Send the log** from `helper\logs\` (the newest file) to the box.

**Before the night:** set `"DryRun": false` in `helper\config.json` (or use `Start-DJSanta.bat -Live`) and keep `"AllowExampleLeaderboard": false` and `"EventKey": "clb-2026-12-18"`. Delete `helper\cache\state-clb-2026-12-18.json` if a rehearsal used the real event key. Set Windows to never sleep or lock while plugged in, and pull the latest repo so `clips/show/` is current.

## Known limits

- **Apple Music web plus Windows media session is untested on Jeff's PC.** Chrome and Edge publish page media sessions to Windows, and Apple Music web should provide title and artist through the Media Session API. Whether it reports song position (needed for the clean pre-end pause) is unknown until the desk test. Without it, the pause happens right after the next song starts.
- Title changes are the boundary signal. If Apple Music web shows the same title for consecutive tracks, or a generic title, the stuck-title fallback (elapsed time) takes over after 8 min.
- The media-key fallback toggles play/pause blindly. It is only used when the session API fails, and in that mode the helper can't tell whether music was playing.
- Live clip timing depends on GitHub: about 2 min worst case through the API, about 6 min in the raw fallback.
- If the PC sleeps, locks with media suspended, or loses Discord's screen share, the helper can't fix it.
