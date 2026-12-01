# DJ Santa

A Windows helper and a set of short DJ Santa clips for **Christmas Lights Bingo** (December 18, 2026).

Jeff's PC plays an Apple Music playlist in a browser and already shares that computer's audio into a Discord voice channel. This helper does not log into Discord and does not stream Apple Music. It just pauses the browser at the right moment, plays a Santa clip through the default Windows sound output (so it rides along with everything else you are sharing), and starts the music again.

No installs are required on the Windows PC. Windows PowerShell 5.1 is enough.

## 1. First test: make sure Discord can hear Santa

This is the most important check. Do it before anything else.

If you use Discord **Go Live on the browser window only**, Discord captures **that app's audio** and will not hear Santa. Clips played by this helper would be silent in the voice channel.

**Share your entire screen with sound** (system audio), or otherwise confirm that non-browser sounds are included. Then:

1. Unzip or clone this repo onto the Windows PC that shares audio into Discord.
2. Double-click `helper\Play-TestClip.bat`.
3. Ask someone in the voice channel whether they heard the welcome clip.

- If they heard Santa: you are on the right share mode. Continue with the helper.
- If they only heard Apple Music, or heard nothing: change the Discord share to the entire screen with sound and run the test clip again.
- If you hear Santa locally but Discord does not, it is almost always the share mode, not the helper.

If Windows SmartScreen or a "this file came from another computer" warning appears, right-click the `.bat`, choose **Properties**, check **Unblock**, then run it again. You can also run this in PowerShell from the `helper` folder:

```powershell
Unblock-File -Path .\*
```

The helper also calls `Unblock-File` on its own files at startup.

## 2. Desk rehearsal with the helper

1. Leave `helper\config.json` with `"DryRun": true` for the first pass. In dry-run the helper plays clips **without** pausing Apple Music, and it logs what it would do.
2. Open Apple Music in **Chrome, Edge, or Firefox** and start the playlist.
3. Double-click `helper\Start-DJSanta.bat`. A console window opens.
4. Confirm the status line shows the current track title. If it says "no browser session", make sure the music is actually playing in a browser (not only a minimized background tab) and that `BrowserAppIdMatch` in the config still matches your browser.
5. Click the helper window so it is focused, then press **N**. Santa should talk. Because this is dry-run, the song keeps going.
6. If that feels good, edit `helper\config.json` and set `"DryRun": false`, or start the helper with:

   ```text
   Start-DJSanta.bat -Live
   ```

7. Press **N** again and confirm the music pauses, the clip plays, and the music resumes.
8. Skip ahead a few tracks (or let songs finish) and confirm a clip plays automatically at a track change, at most once every 3 songs (configurable).
9. Press **K** to turn interjections off, skip another track, and confirm Santa stays quiet. Press **K** again to re-enable.
10. Press **S** to hear the sign-off, then **Q** to quit.

Do a full rehearsal on this PC, in the same Discord channel and share mode you will use on December 18.

## 3. How it behaves on the night

- The helper watches the browser's media session (title, artist, playing vs paused) and pauses or resumes **that** session. It does not blindly poke whichever app last handled a media key, unless the session API fails, in which case it falls back to the Play/Pause media key and tells you so.
- After the helper starts, the song that is already playing is not interrupted. Press **N** if you want the welcome clip right away. Otherwise the first automatic clip is due on the next track change (welcome/intro, unless a fresh leaderboard clip is waiting). After that, a clip is due at most once every 3 songs.
- Clip priority is **leaderboard, then intro, then evergreen**. The sign-off is only played when you press **S**.
- Live leaderboard clips expire about 10 minutes after their `created` timestamp and are phrased as "last I checked." Santa never declares a winner; final results stay "pending North Pole review." Example leaderboard clips (like the one in this repo) do not expire, so you can use them in rehearsal. Set `"AllowExampleLeaderboard": false` before the real drive if you do not want the fake standings example on the air.
- Every 60 seconds the helper downloads `manifest.json` from GitHub and caches any new MP3s. If the download fails, it keeps playing cached evergreen clips. Already-played clip IDs are stored in `helper\cache\played.json` so they are not repeated. Delete that file if you want to hear the same clips again in a later rehearsal.
- Clips are played with `System.Windows.Media.MediaPlayer` (no second player window). Volume is `0.85` by default (0.0–1.0 in the config).
- A kill-switch hotkey (**K**) stops all DJ interjections until you press **K** again.
- Hotkeys are **not** global. The helper console must be the focused window.

## 4. Configuration

`helper\config.json` (see also `helper\config.example.json`):

| Key | Default | Meaning |
| --- | --- | --- |
| `SongsBetweenClips` | `3` | Play a clip at most once every N songs |
| `BrowserAppIdMatch` | `chrome\|msedge\|firefox\|microsoftedge` | Regex matched against the media session's `SourceAppUserModelId` |
| `CacheDir` | blank = `helper\cache` | Local clip cache and played log |
| `Volume` | `0.85` | Clip loudness, 0.0–1.0 |
| `DryRun` | `true` | Play clips without pausing Apple Music |
| `SyncIntervalSeconds` | `60` | How often to refresh the GitHub manifest |
| `ManifestUrl` | the raw GitHub URL for this repo's `manifest.json` | |
| `LeaderboardMaxAgeMinutes` | `10` | Live (non-example) leaderboard clips older than this are skipped |
| `AllowExampleLeaderboard` | `true` | Allow the rehearsal standings example to be selected |
| `PlayIntroOnFirstTrackChange` | `true` | First track change can trigger the welcome/intro |
| `PollIntervalMilliseconds` | `400` | How often to poll the current track and keys |

Command-line overrides (passed through the `.bat`): `-DryRun`, `-Live`, `-ConfigPath path`.

## 5. Voice and clip scripts

Clips were generated with [edge-tts](https://pypi.org/project/edge-tts/) plus a light ffmpeg pass (about 1.5 semitones down, a short echo/reverb, and loudness normalized to about **-16 LUFS** so they sit with the music). Each clip is under 20 seconds.

**Voice:** `en-US-GuyNeural`, rate `-8%`, pitch `-8Hz`, then the ffmpeg pitch-down. `en-US-DavisNeural` was not in the catalog. `en-GB-RyanNeural`, `en-US-ChristopherNeural`, and `en-US-AndrewNeural` were also tried; Guy sounded the most like a jolly, slightly older North Pole DJ after the processing.

Scripts:

- **welcome-001** (intro, 17.2s): "Ho ho ho! DJ Santa coming at you live from the sleigh. Welcome to Christmas Lights Bingo! Eyes peeled, pencils ready, and if you see an inflatable snowman, wave — that's my intern. Let's roll!"
- **intro-classic-001** (intro, 11.9s): "Up next: a holiday classic so catchy even my reindeer are hoof-tapping on the roof. Don't blame me if you hum this at the next red light. Here it comes!"
- **intro-cookies-001** (intro, 12.0s): "Hold onto your Santa hats, folks. The next number is coming in hotter than a tray of fresh cookies left out... and I do appreciate the cookies. Let's spin it!"
- **evergreen-rudolph-001** (evergreen, 13.9s): "Quick North Pole news: Rudolph's nose is not a decoration. It's a union-mandated safety light. Drive safe out there, keep those bingo cards handy, and we'll be right back with more cheer!"
- **evergreen-snowmen-001** (evergreen, 14.9s): "Elf update: I asked the workshop for a traffic report. They said, Looks lit. That's not helpful, Gary. Keep your eyes peeled for inflatable snowmen, and stay sharp on those cards!"
- **leaderboard-example-001** (leaderboard, example, 15.0s): "Last I checked, the Jingle Belters had five squares marked, and the Candy Cane Crew were right behind with four. Nobody is locked in, and the final results are pending North Pole review. Keep those pencils moving!"
- **signoff-001** (signoff, 17.1s): "That's a wrap from DJ Santa! Great route, great lights, great company. Final standings are pending North Pole review, so no gloating yet. Get home safe, hug your people, and ho ho ho... I'm out!"

`clips/demo-welcome.mp3` is a copy of the welcome clip, kept under that name so it is easy to attach or play as a voice demo.

## 6. Regenerating clips (build machine, not the Windows PC)

```text
python -m venv .venv
.venv\Scripts\pip install -r tools/requirements.txt
# Linux/macOS: source .venv/bin/activate && pip install -r tools/requirements.txt
# ffmpeg must be on PATH

python tools/generate_clip.py --id welcome-001 --type intro --output clips/welcome.mp3 --text "..." --rate=-8% --pitch=-8Hz
```

Values that start with a minus sign must be passed as `--rate=-8%` and `--pitch=-8Hz`.

`tools/leaderboard_snapshot.py` is a **read-only** standings helper for later, live clips. It uses only `SUPABASE_URL` and `SUPABASE_ANON_KEY` (the public anon key). Never put the service role key in the environment for this tool, and never commit secrets. It skips `test=true` rows and the developer stubs **B5SUM / Jeff Test** and **YJQUF / Kat Test**, prints what remains, and suggests a "last I checked..." script that does not declare a winner.

The December 2026 snapshot used to record the example clip had no real event teams after those filters (the only leftover rows were still named Test3 / Test4, which were not announced). The example uses clearly fake names and is marked `"example": true` in `manifest.json`.

## 7. Files

```text
helper/Start-DJSanta.bat    Double-click this to run the helper
helper/DJSanta.ps1          The helper itself
helper/Play-TestClip.bat    Discord audio-path test (welcome clip only)
helper/config.json          Settings for the PC (DryRun starts on)
manifest.json               Clip index the helper syncs from GitHub
clips/*.mp3                 The Santa clips
tools/generate_clip.py      Text to processed MP3 + manifest entry
tools/leaderboard_snapshot.py
```

The helper downloads updates from:

https://raw.githubusercontent.com/jtpenoyer/dj-santa/main/manifest.json
