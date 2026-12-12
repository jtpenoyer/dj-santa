# DJ Elf King (repo: dj-santa)

A Windows helper and a set of short **DJ Elf King** clips (Santa's swamped, so his elf is running the North Pole radio booth) for **Christmas Lights Bingo** (December 18, 2026).

Jeff's PC plays an Apple Music playlist in a browser and already shares that computer's audio into a Discord voice channel. This helper does not log into Discord and does not stream Apple Music. It just pauses the browser at the right moment, plays a DJ clip through the default Windows sound output (so it rides along with everything else you are sharing), and starts the music again.

No installs are required on the Windows PC. Windows PowerShell 5.1 is enough.

## 1. First test: make sure Discord can hear the DJ

This is the most important check. Do it before anything else.

If you use Discord **Go Live on the browser window only**, Discord captures **that app's audio** and will not hear the DJ. Clips played by this helper would be silent in the voice channel.

**Share your entire screen with sound** (system audio), or otherwise confirm that non-browser sounds are included. Then:

1. Unzip or clone this repo onto the Windows PC that shares audio into Discord.
2. Double-click `helper\Play-TestClip.bat`.
3. Ask someone in the voice channel whether they heard the welcome clip.

- If they heard the DJ: you are on the right share mode. Continue with the helper.
- If they only heard Apple Music, or heard nothing: change the Discord share to the entire screen with sound and run the test clip again.
- If you hear the DJ locally but Discord does not, it is almost always the share mode, not the helper.

If Windows SmartScreen or a "this file came from another computer" warning appears, right-click the `.bat`, choose **Properties**, check **Unblock**, then run it again. You can also run this in PowerShell from the `helper` folder:

```powershell
Unblock-File -Path .\*
```

The helper also calls `Unblock-File` on its own files at startup.

## 2. Autopilot (the night) and desk test

The helper runs the whole show unattended: Jeff is in the car playing bingo. **Full details, the live-clip manifest schema, the timing contract and the desk-test checklist are in [docs/autopilot.md](docs/autopilot.md).**

- **Desk test:** `helper\Start-DeskTest.bat` (DryRun, a spot after every song, fake live clips from `helper\Add-TestLiveClip.bat 03`, `... 15 -Final`). It already starts from spot 1; you do not need to pass `-ResetState`. If a duck falls back to pause, run `helper\List-AudioSessions.bat` while music plays (the log starts with raw HRESULTs and device counts) and send that file. Optionally run `helper\Install-SoundVolumeView.bat` once for the official NirSoft `svcl.exe` fallback.
- **The night:** set `"DryRun": false` in `helper\config.json` (or run `Start-DJSanta.bat -Live`), double-click `helper\Start-DJSanta.bat`, start the Apple Music playlist, and leave it. Press **Q** to quit. There are no other keys.
- Logs for the post-mortem go to `helper\logs\autopilot-<time>.log`.

## 3. How it behaves on the night

- It watches the browser's media session. After every **2 songs** (and at least 5 min, at most 10 min since the last spot) it fires at the song boundary — right after the next song starts (Apple Music web does not report song position).
- **Canned spots** duck the browser's per-app volume to 40% (about -8 dB), talk over the new song's intro, then fade back up, like a radio talk-up. **Live leaderboard clips** and the **finale** still pause the music fully, then resume with a short fade-in. If the browser audio session can't be set, a duck spot falls back to a pause. The original volume is always restored, including after a crash.
- Spots follow `helper\run-of-show.json` (mirrors `docs/run-of-show.md`): 15 spots plus OT1 to OT4. Each item has a `mode` (`duck` or `pause`). Canned spots are files in `clips/show/`. Live leaderboard slots (03, 05, 07, 09, 11, 13, 14, OT2, OT4) play the newest live clip published by `tools/publish_live_clip.py`.
- If a live clip isn't ready, the next canned spot plays instead (and is ducked) and the live slot waits for the next gap. Newest live clip wins, and superseded clips are skipped.
- Live clips are only played if their `event_key` matches tonight's and their size and sha256 match the manifest. Example (made-up) standings play only with `"AllowExampleLeaderboard": true`, which is for desk tests.
- When the manifest's `final` flag is set (after the 3rd-place bingo), it pauses, plays the final live clip and the sign-off, fades the music back in, then stops and leaves the music playing.
- Out of canned spots before the game ends? It alternates any new overtime live boards with spare clips.
- Live leaderboard lines say "last I checked". The DJ never declares a winner, and final results stay "pending North Pole review."

## 4. Configuration

`helper\config.json` (night) and `helper\config.desktest.json` (desk test). The main keys:

| Key | Night default | Meaning |
| --- | --- | --- |
| `DryRun` | `true` until the night | Play spots without pausing Apple Music |
| `EventKey` | `clb-2026-12-18` | Only live clips with this event_key are played |
| `SongsBetweenSpots` | `2` | Songs between spots |
| `MinGapMinutes` / `MaxGapMinutes` | `5` / `10` | Spacing limits between spots |
| `MaxBoundaryWaitSeconds` | `240` | After the max gap, how long to wait for a song change before playing mid-song |
| `UseTimelineForTrackEnd` / `EndOfTrackLeadSeconds` | `true` / `1.0` | Pause just before a song ends, if the browser reports position |
| `AssumedSongMinutes` / `TrackStuckMinutes` | `3.5` / `8` | Elapsed-time fallback when track changes stop arriving |
| `PausedGraceSeconds` | `90` | If music is paused when a spot is due, wait this long, then play the spot anyway |
| `AllowExampleLeaderboard` | `false` | Allow made-up example live clips (desk test only) |
| `LiveSource` | `github` | `github` (contents API with raw fallback) or `local` (desk test folder) |
| `SyncIntervalSeconds` | `60` | Manifest poll interval |
| `LiveMaxAgeMinutes` | `25` | Skip live clips older than this |
| `Volume` | `0.85` | Clip loudness in pause mode, 0.0 to 1.0 |
| `DuckLevel` | `0.40` | Music level during a canned talk-up (~−8 dB, radio practice) |
| `FadeDownMs` / `FadeUpMs` | `700` / `1800` | Duck fade times |
| `PreRollMs` / `TailMs` | `200` / `400` | Pause after fade-down / before fade-up |
| `PauseFadeDownMs` / `PauseFadeInMs` | `250` / `900` | Quiet dip before a pause, fade-in after resume |
| `DuckVoiceVolume` | `1.0` | Voice level during a duck (music is already ducked; no re-render) |
| `BrowserAppIdMatch` | `chrome\|msedge\|firefox\|...` | Regex for the browser's media session app id |
| `AudioSessionMatch` | (empty) | Optional extra regex for ducking: process, parent, display name, or session id |
| `DryRunStartTitle` / `DryRunStartArtist` | `""` / `""` | Dry run only: start mid-show at this song (case-insensitive substrings on title AND artist; exactly one match, else `START SONG ERROR` with the closest matches and exit code 2). Items pinned before it are skipped and logged; the helper presses Next until it plays. Example: `"Silent Night"` / `"Cole"`. Blank = from the top. See `docs/dryrun-full.md`. |
| `SnAEarlySeconds` / `SnAOutAtSongSeconds` / `SnScratchAtSeconds` | `5.0` / `2.0` / `15.0` | SN bit (Jeff t284u): SN-A starts this long before the Grinch ends; SN-A's speech ends this far into Silent Night; the SN-B scratch onset cuts Silent Night this far in |
| `SnDetectLagSeconds` / `SkipLeadSeconds` | `1.0` / `0.6` | SN bit: detection-lag correction for the Grinch end; Next is pressed this long before SN-B's last word |

Command-line overrides (passed through the `.bat`): `-DryRun`, `-Live`, `-ConfigPath path`, `-ResetState`.

## 5. Voice and clip scripts

**Persona:** DJ Elf King, broadcasting from the North Pole because Santa's swamped. High energy, a little snarky, always family-friendly: workshop overtime, being short, pointy shoes, Santa's management style, reindeer drama. Scripts live in `tools/clip_scripts.json`. Keep each line around 150 to 200 characters (credits), and avoid words TTS tends to flub, such as "live" (say "lyve" if you must) and "intern".

**Voice (awaiting Jeff's OK):** [ElevenLabs](https://elevenlabs.io) `eleven_multilingual_v2`, library voice **Tyler Cruz - Cool Energetic DJ** (`SA7eD52NRr8WAehitVt1`). Post-processing is light: a high-pass filter, a touch of room echo, and two-pass loudness normalization to about **-16 LUFS** so clips sit with the music. Every clip is whisper-checked against its script, and only re-rolled for a real word error.

**Credits:** ElevenLabs charges about 1 credit per character on this model (a 175-character line costs about 175 credits). The free account has 10,000 credits and no reset before December 18, so spend them carefully. The current set used 1,907 credits (7 lines plus 3 lines rewritten for tone); the 4-voice audition before that used 432.

**Backends** in `tools/generate_clip.py`:
- `--backend elevenlabs` (default). With `ELEVENLABS_API_KEY` set it calls the API directly. Without a key, make the take with the ElevenLabs connector and post-process it with `--from-audio take.mp3`.
- `--backend edge --preset dj`: free edge-tts fallback (`en-US-RogerNeural` +10% +2Hz). Fast, but it mispronounced "live" and "intern", so it is only a backup.
- `--preset santa`, `--backend f5`, `--backend xtts`: earlier experiments (pitched-down edge Santa, and F5-TTS / XTTS-v2 voice clones, both non-commercial licenses). Kept in the code, not in use. The clone reference recording stays in `voice-ref/` on the build machine and is not in this repo.

**Leaderboard clips:** real team names and standings won't exist until the night of the drive (December 18), so no standings clips are pre-generated. Live leaderboard clips get made on the night from fresh standings; the exact approach is still being decided. An ElevenLabs line takes seconds, so it fits easily between interjections (every 2 to 3 songs), but each one costs credits. The only leaderboard clip in the repo is `leaderboard-example`, which uses made-up team names and is marked `"example": true`.

Scripts:

- **welcome-001** (intro, 13.4s): "Hey hey, North Pole! DJ Elf King on the mic! Santa's stuck in a meeting about the naughty list, so the short guy in pointy shoes is running the show. Welcome to Christmas Lights Bingo, let's roll!"
- **intro-classic-001** (intro, 9.5s): "Up next, a holiday classic the workshop has played four thousand times this week. Yes, we're on overtime. No, Santa didn't approve it. Crank it up anyway!"
- **intro-cookies-001** (intro, 10.5s): "Hold onto your hats, folks! This next one is hotter than a tray of fresh cookies, and yes, I already ate two. Don't tell Santa. DJ Elf King, spinning it now!"
- **evergreen-rudolph-001** (evergreen, 12.5s): "Reindeer drama update: Rudolph says his nose is a safety light, Dasher says it's showing off. I say keep your bingo cards handy and your eyes on the road. Elf King, back soon!"
- **evergreen-snowmen-001** (evergreen, 11.1s): "Elf King traffic report: the workshop says the roads look lit. Thanks, Gary, very helpful. Watch out for inflatable snowmen, they're sneaky, and stay sharp on those cards!"
- **leaderboard-example-001** (leaderboard, example, 12.0s): "Leaderboard check! Last I heard, the Jingle Belters had five squares, and the Candy Cane Crew were right behind with four. Nothing's official until North Pole review. Keep going!"
- **signoff-001** (signoff, 12.7s): "That's a wrap from DJ Elf King! Santa wants his mic back, and my pointy shoes are killing me. Final standings are pending North Pole review. Drive safe, and happy holidays!"

`clips/demo-welcome.mp3` is a copy of the welcome clip, kept under that name so it is easy to attach or play as a voice demo.

## 6. Regenerating clips (build machine, not the Windows PC)

The ElevenLabs backend needs only the standard library and ffmpeg (plus `ELEVENLABS_API_KEY`, never committed). The edge fallback needs `.venv` with edge-tts. The optional clone backends run in their own virtual environments next to the repo (gitignored) and need the reference recording in `voice-ref/ref-a.wav`:

```text
# F5-TTS (optional clone)
python3 -m venv .venv-clone
.venv-clone/bin/pip install torch torchaudio --index-url https://download.pytorch.org/whl/cpu
.venv-clone/bin/pip install f5-tts

# XTTS-v2 (fast fallback): needs transformers < 5
python3 -m venv .venv-clone-xtts
.venv-clone-xtts/bin/pip install torch torchaudio torchcodec --index-url https://download.pytorch.org/whl/cpu
.venv-clone-xtts/bin/pip install coqui-tts six "transformers>=4.57,<5"

# edge-tts (fallback)
python3 -m venv .venv && .venv/bin/pip install -r tools/requirements.txt

# ffmpeg must be on PATH. generate_clip.py itself only needs the standard library.
python3 tools/generate_clip.py --id welcome-001 --type intro --output clips/welcome.mp3 --text "..."            # ElevenLabs (needs ELEVENLABS_API_KEY)
python3 tools/generate_clip.py --from-audio take.mp3 --id welcome-001 --type intro --output clips/welcome.mp3 --text "..."  # post-process a connector take
python3 tools/generate_clip.py --backend edge --id ... --type ... --output ... --text "..."                        # free edge DJ fallback
python3 tools/generate_clip.py --preset santa --id ... --type ... --output ... --text "..."                         # old pitched-down Santa
python3 tools/generate_clip.py --backend f5 --id ... --type ... --output ... --text "..."                           # clone (slow)
python3 tools/generate_clip.py --backend xtts --seed 12 --id ... --type ... --output ... --text "..."               # clone (fast)
```

Edge options: `--preset dj|santa`, and `--voice`, `--rate=+10%`, `--pitch=+2Hz` to override a preset (values with a sign must be passed with `=`). Clone options: `--seed N` (re-roll a garbled take), `--speed 0.95` (F5 pace), `--ref-wav`, `--ref-text`.

`tools/leaderboard_snapshot.py` is a **read-only** standings helper for the live clips on the night. It uses only `SUPABASE_URL` and `SUPABASE_ANON_KEY` (the public anon key). Never put the service role key in the environment for this tool, and never commit secrets. It skips `test=true` rows and the developer stubs **B5SUM / Jeff Test** and **YJQUF / Kat Test**, prints what remains, and suggests a "last I checked..." script that does not declare a winner.

The example leaderboard clip uses clearly fake names and is marked `"example": true` in `manifest.json`.

## 7. Files

```text
helper/Start-DJSanta.bat    Double-click this to run the autopilot on the night
helper/DJSanta.ps1          The autopilot
helper/DjBrowserVolume.cs   Core Audio per-app volume, compiled at start
helper/List-AudioSessions.bat  Diagnostic: list every audio session + HRESULT trace
helper/Install-SoundVolumeView.bat  Optional official NirSoft svcl.exe ducking fallback
helper/run-of-show.json     Spot order, finale, spares, and duck/pause mode
helper/config.json          Settings for the night (DryRun starts on)
helper/Start-DeskTest.bat   Desk test (config.desktest.json, fake live clips)
helper/Add-TestLiveClip.*   Fake a live clip for the desk test
helper/Play-TestClip.bat    Discord audio-path test (welcome clip only)
manifest.json               Canned clip catalog + live clip list the helper syncs from GitHub
clips/*.mp3                 Current DJ Elf King clips (stand-ins / spares)
clips/show/                 Canned spots for the night, named <spot>-<type>-<slug>.mp3
live/<event_key>/           Live clips published on the night
tools/publish_live_clip.py  Box side: add a finished live MP3 to the manifest, commit, push
tools/generate_clip.py      Text to processed MP3 + manifest entry (f5 / xtts / edge)
tools/clone_tts.py          Voice-clone worker used by generate_clip.py
tools/leaderboard_snapshot.py
```

The helper reads `manifest.json` through the GitHub contents API (`jtpenoyer/dj-santa`, branch `main`), and falls back to https://raw.githubusercontent.com/jtpenoyer/dj-santa/main/manifest.json.
