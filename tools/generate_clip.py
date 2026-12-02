#!/usr/bin/env python3
"""Turn a short DJ Elf King script into a processed MP3 and update manifest.json.

Designed to run on the build machine (Linux or macOS) with edge-tts and ffmpeg.
Not needed on the Windows PC that plays the clips.

Backends (--backend) and presets (--preset):
  elevenlabs (DEFAULT) DJ Elf King: ElevenLabs eleven_multilingual_v2, library voice
                     "Tyler Cruz - Cool Energetic DJ" (SA7eD52NRr8WAehitVt1). Costs ~1 credit per
                     character, so keep lines ~150-200 chars. Two ways in:
                       * ELEVENLABS_API_KEY set: calls the ElevenLabs API directly.
                       * no key: generate the line elsewhere (e.g. the ElevenLabs MCP connector),
                         then pass the MP3 with --from-audio; this script only post-processes it.
  edge + preset dj   Fallback: Energetic, non-Santa Christmas radio DJ: edge-tts
                     en-US-RogerNeural, rate +10%, pitch +2Hz, natural pitch, a touch of room.
                     Takes ~2-3 s per clip.
  edge + preset santa  The original prototype voice: en-US-GuyNeural, -8% / -8Hz, then a
                     ~1.5 semitone pitch-down and a heavier echo. (Rejected by Jeff.)
  f5    Voice clone with F5-TTS (non-commercial weights) via tools/clone_tts.py in .venv-clone.
        Slow on CPU (~4-14 min per clip). Kept for reference; not in use.
  xtts  Voice clone with Coqui XTTS-v2 (non-commercial CPML) via tools/clone_tts.py in
        .venv-clone-xtts. ~20 s per clip, re-roll --seed if garbled. Kept for reference.
Clone backends read the reference recording from voice-ref/ (gitignored: it's the owner's
real voice and stays off the public repo). No pitch shift is applied to clones.
"""
from __future__ import annotations

import argparse
import json
import shutil
import subprocess
import sys
import tempfile
from datetime import datetime, timezone
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[1]
DEFAULT_MANIFEST = REPO_ROOT / "manifest.json"
ELEVEN_VOICE_ID = "SA7eD52NRr8WAehitVt1"  # Tyler Cruz - Cool Energetic DJ (ElevenLabs library)
ELEVEN_VOICE_NAME = "Tyler Cruz"
ELEVEN_MODEL = "eleven_multilingual_v2"
# Expressive but stable enough to keep words clean.
ELEVEN_SETTINGS = {"stability": 0.35, "similarity_boost": 0.8, "style": 0.45, "use_speaker_boost": True}

# "santa" preset (original prototype voice)
DEFAULT_VOICE = "en-US-GuyNeural"
# Slightly slower and lower at the TTS stage, then a mild extra pitch-down in ffmpeg.
DEFAULT_RATE = "-8%"
DEFAULT_PITCH = "-8Hz"
PITCH_RATIO = 0.917  # ~1.5 semitones down
TARGET_LUFS = -16.0
MAX_SECONDS = 20.0

# "dj" preset (default): energetic, non-Santa Christmas radio DJ (edge-tts, no pitch-down).
# Picked from Roger / Guy / Brian / Andrew / Christopher trials (widest pitch range, upbeat).
# Runners-up: en-US-GuyNeural +12% +3Hz ("Passion"), en-US-BrianNeural +12% +3Hz (casual, quick).
DJ_VOICE = "en-US-RogerNeural"  # edge catalog style: "Lively"
DJ_RATE = "+10%"
DJ_PITCH = "+2Hz"
PRESETS = {
    "dj": (DJ_VOICE, DJ_RATE, DJ_PITCH),
    "santa": (DEFAULT_VOICE, DEFAULT_RATE, DEFAULT_PITCH),
}

CLONE_PYTHON = {
    "xtts": REPO_ROOT / ".venv-clone-xtts" / "bin" / "python",
    "f5": REPO_ROOT / ".venv-clone" / "bin" / "python",
}
DEFAULT_REF_WAV = REPO_ROOT / "voice-ref" / "ref-a.wav"
DEFAULT_REF_TEXT = "Oh ho ho ho ho! Merry Christmas! This is DJ Santa coming to you live from the North Pole."
CLONE_VOICE_LABEL = {"xtts": "clone:xtts-v2", "f5": "clone:f5-tts"}

# Voices tried for this prototype (DavisNeural was not in the edge-tts catalog):
#   en-US-GuyNeural        - chosen: warm, passionate, sits well after pitch-down
#   en-GB-RyanNeural       - friendly, a bit too British for this North Pole DJ
#   en-US-ChristopherNeural - authoritative, a little stiff / newscaster
#   en-US-AndrewNeural     - warm but rushed even at -8% rate


def iso_now() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def run(cmd: list[str], *, capture: bool = False, check: bool = True) -> subprocess.CompletedProcess:
    return subprocess.run(cmd, check=check, text=True, capture_output=capture)


def probe_sample_rate(path: Path) -> int:
    result = run(
        [
            "ffprobe",
            "-v",
            "error",
            "-select_streams",
            "a:0",
            "-show_entries",
            "stream=sample_rate",
            "-of",
            "default=nw=1:nk=1",
            str(path),
        ],
        capture=True,
    )
    try:
        return int(result.stdout.strip())
    except ValueError:
        return 24000


def probe_duration(path: Path) -> float:
    result = run(
        [
            "ffprobe",
            "-v",
            "error",
            "-show_entries",
            "format=duration",
            "-of",
            "default=nw=1:nk=1",
            str(path),
        ],
        capture=True,
    )
    return float(result.stdout.strip())


def parse_loudnorm_json(stderr: str) -> dict:
    start = stderr.rfind("{")
    end = stderr.rfind("}")
    if start == -1 or end == -1 or end <= start:
        raise RuntimeError(f"Could not parse loudnorm stats:\n{stderr}")
    return json.loads(stderr[start : end + 1])


def tts_to_mp3(text: str, dest: Path, voice: str, rate: str, pitch: str) -> None:
    edge = shutil.which("edge-tts")
    if not edge:
        # Prefer the repo venv if the tool isn't on PATH.
        candidate = REPO_ROOT / ".venv" / "bin" / "edge-tts"
        if candidate.exists():
            edge = str(candidate)
        else:
            raise SystemExit("edge-tts is not installed. See tools/requirements.txt.")
    dest.parent.mkdir(parents=True, exist_ok=True)
    # edge-tts argparse also treats values starting with "-" as flags,
    # so pass --rate=-8% / --pitch=-8Hz as a single token.
    run(
        [
            edge,
            f"--voice={voice}",
            f"--rate={rate}",
            f"--pitch={pitch}",
            "--text",
            text,
            "--write-media",
            str(dest),
        ]
    )


def eleven_to_mp3(text: str, dest: Path, voice_id: str, model: str) -> None:
    import os
    import urllib.request

    key = os.environ.get("ELEVENLABS_API_KEY")
    if not key:
        raise SystemExit(
            "ELEVENLABS_API_KEY is not set. Generate the line with the ElevenLabs connector "
            "(voice %s, model %s) and rerun with --from-audio path/to/take.mp3." % (voice_id, model)
        )
    body = json.dumps({"text": text, "model_id": model, "voice_settings": ELEVEN_SETTINGS}).encode()
    req = urllib.request.Request(
        f"https://api.elevenlabs.io/v1/text-to-speech/{voice_id}?output_format=mp3_44100_128",
        data=body,
        headers={"xi-api-key": key, "Content-Type": "application/json", "Accept": "audio/mpeg"},
        method="POST",
    )
    dest.parent.mkdir(parents=True, exist_ok=True)
    with urllib.request.urlopen(req, timeout=120) as resp:
        dest.write_bytes(resp.read())
    print(f"ElevenLabs: ~{len(text)} credits ({len(text)} chars, {model})")


def clone_to_wav(
    model: str, text: str, dest: Path, ref_wavs: list[str], ref_text: str, seed: int,
    speed: float = 0.95,
) -> None:
    py = CLONE_PYTHON[model]
    if not py.exists():
        raise SystemExit(f"{py} not found. Create the clone venv first (see tools/clone_tts.py).")
    # XTTS/F5 read "wave — that's" oddly; a plain pause reads better.
    spoken = text.replace(" — ", "... ").replace("—", ", ")
    cmd = [str(py), str(REPO_ROOT / "tools" / "clone_tts.py"), "--model", model,
           "--text", spoken, "--out", str(dest), "--seed", str(seed), "--ref-text", ref_text, "--speed", str(speed)]
    for r in ref_wavs:
        cmd += ["--ref-wav", r]
    dest.parent.mkdir(parents=True, exist_ok=True)
    run(cmd)


def process_audio(src: Path, dest: Path, *, clone: bool = False, plain: bool = False) -> dict:
    rate = probe_sample_rate(src)
    atempo = 1.0 / PITCH_RATIO
    # atempo must stay in 0.5–2.0; our ratio is ~1.09.
    pitch_filter = (
        f"asetrate={rate}*{PITCH_RATIO},aresample=44100,atempo={atempo:.6f},"
        "aecho=0.8:0.88:40|80:0.25|0.12"
    )
    if plain:
        # DJ fallback: natural pitch, just a touch of room and the loudness pass.
        pitch_filter = "highpass=f=70,aecho=0.8:0.6:40|70:0.08|0.05,aresample=44100"
    elif clone:
        # Keep the cloned voice's natural pitch; cap long pauses at ~0.45 s; subtle room only.
        pitch_filter = (
            "highpass=f=70,"
            "silenceremove=start_periods=1:start_threshold=-45dB:stop_periods=-1"
            ":stop_duration=0.45:stop_threshold=-45dB,"
            "aecho=0.8:0.6:45|75:0.10|0.06,apad=pad_dur=0.3,aresample=44100"
        )
    pass1 = run(
        [
            "ffmpeg",
            "-hide_banner",
            "-y",
            "-i",
            str(src),
            "-af",
            f"{pitch_filter},loudnorm=I={TARGET_LUFS}:TP=-1.5:LRA=11:print_format=json",
            "-f",
            "null",
            "-",
        ],
        capture=True,
        check=True,
    )
    # ffmpeg writes loudnorm JSON to stderr
    stats = parse_loudnorm_json(pass1.stderr)
    loudnorm2 = (
        f"{pitch_filter},"
        f"loudnorm=I={TARGET_LUFS}:TP=-1.5:LRA=11"
        f":measured_I={stats['input_i']}"
        f":measured_TP={stats['input_tp']}"
        f":measured_LRA={stats['input_lra']}"
        f":measured_thresh={stats['input_thresh']}"
        f":offset={stats['target_offset']}"
        f":linear=true"
    )
    dest.parent.mkdir(parents=True, exist_ok=True)
    run(
        [
            "ffmpeg",
            "-hide_banner",
            "-y",
            "-i",
            str(src),
            "-af",
            loudnorm2,
            "-ar",
            "44100",
            "-ac",
            "1",
            "-b:a",
            "192k",
            str(dest),
        ],
        capture=True,
    )
    duration = probe_duration(dest)
    return {"duration": duration, "measured": stats}


def load_manifest(path: Path) -> dict:
    if not path.exists():
        return {"updated": iso_now(), "clips": []}
    return json.loads(path.read_text(encoding="utf-8"))


def upsert_manifest(
    manifest_path: Path,
    *,
    clip_id: str,
    clip_type: str,
    file_rel: str,
    text: str,
    duration: float,
    example: bool,
    created: str | None,
    voice: str = DJ_VOICE,
) -> None:
    manifest = load_manifest(manifest_path)
    clips = manifest.get("clips") or []
    existing = next((c for c in clips if c.get("id") == clip_id), None)
    created_at = created or (existing.get("created") if existing else None) or iso_now()
    entry = {
        "id": clip_id,
        "type": clip_type,
        "file": file_rel.replace("\\", "/"),
        "text": text,
        "created": created_at,
        "duration": round(duration, 3),
        "example": bool(example),
        "voice": voice,
    }
    if existing:
        clips = [entry if c.get("id") == clip_id else c for c in clips]
    else:
        clips.append(entry)
    manifest["clips"] = clips
    manifest["updated"] = iso_now()
    manifest_path.write_text(json.dumps(manifest, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")


def main() -> int:
    parser = argparse.ArgumentParser(description="Generate a DJ Elf King MP3 and upsert manifest.json")
    parser.add_argument("--id", required=True, help="Stable clip id, e.g. welcome-001")
    parser.add_argument(
        "--type",
        required=True,
        choices=["intro", "evergreen", "leaderboard", "signoff"],
        help="Clip category used by the helper's priority picker",
    )
    parser.add_argument("--text", required=True, help="Spoken script (keep under ~20 seconds)")
    parser.add_argument("--output", required=True, help="Output MP3 path, repo-relative or absolute")
    parser.add_argument("--manifest", default=str(DEFAULT_MANIFEST))
    parser.add_argument("--voice", default=None, help="edge-tts voice (overrides the preset)")
    parser.add_argument("--rate", default=None, help="edge-tts rate, e.g. --rate=+10%% (overrides the preset)")
    parser.add_argument("--pitch", default=None, help="edge-tts pitch, e.g. --pitch=+2Hz (overrides the preset)")
    parser.add_argument("--example", action="store_true", help="Mark as an example (not live standings)")
    parser.add_argument(
        "--created",
        default=None,
        help="ISO-8601 created timestamp (UTC). Leaderboard clips expire ~10 minutes after this.",
    )
    parser.add_argument("--no-manifest", action="store_true")
    parser.add_argument("--backend", choices=["elevenlabs", "edge", "f5", "xtts"], default="elevenlabs",
                        help="TTS engine: elevenlabs (default, DJ Elf King), edge (free fallback), or f5/xtts clones (not in use)")
    parser.add_argument("--from-audio", default=None,
                        help="Skip synthesis: post-process this existing take (e.g. an ElevenLabs MP3 made via the connector)")
    parser.add_argument("--eleven-voice-id", default=ELEVEN_VOICE_ID)
    parser.add_argument("--eleven-model", default=ELEVEN_MODEL)
    parser.add_argument("--ref-wav", action="append", default=None,
                        help=f"Clone reference WAV (repeatable). Default {DEFAULT_REF_WAV.relative_to(REPO_ROOT)}")
    parser.add_argument("--ref-text", default=DEFAULT_REF_TEXT, help="Transcript of the reference (f5)")
    parser.add_argument("--preset", choices=["dj", "santa", "dj-fallback"], default="dj",
                        help="edge voice preset: dj (default, upbeat radio DJ) or santa (old pitched-down voice). "
                             "dj-fallback is an alias for dj.")
    parser.add_argument("--seed", type=int, default=7, help="Clone sampling seed; re-roll if garbled")
    parser.add_argument("--speed", type=float, default=0.95, help="F5 speaking speed (1.0 = reference pace)")
    args = parser.parse_args()

    output = Path(args.output)
    if not output.is_absolute():
        output = (REPO_ROOT / output).resolve()

    with tempfile.TemporaryDirectory(prefix="dj-elf-king-") as tmp:
        if args.backend == "elevenlabs":
            if args.from_audio:
                raw = Path(args.from_audio)
            else:
                raw = Path(tmp) / "raw.mp3"
                eleven_to_mp3(args.text, raw, args.eleven_voice_id, args.eleven_model)
            info = process_audio(raw, output, plain=True)
            name = ELEVEN_VOICE_NAME if args.eleven_voice_id == ELEVEN_VOICE_ID else args.eleven_voice_id
            voice_label = f"elevenlabs:{name} ({args.eleven_voice_id}) {args.eleven_model}"
        elif args.backend == "edge":
            preset = "dj" if args.preset == "dj-fallback" else args.preset
            pv, pr, pp = PRESETS[preset]
            voice, rate, pitch = args.voice or pv, args.rate or pr, args.pitch or pp
            raw = Path(tmp) / "raw.mp3"
            tts_to_mp3(args.text, raw, voice, rate, pitch)
            info = process_audio(raw, output, plain=(preset == "dj"))
            voice_label = voice if preset == "santa" else f"{voice} {rate} {pitch} (dj)"
        else:
            raw = Path(tmp) / "raw.wav"
            refs = args.ref_wav or [str(DEFAULT_REF_WAV)]
            clone_to_wav(args.backend, args.text, raw, refs, args.ref_text, args.seed, args.speed)
            info = process_audio(raw, output, clone=True)
            voice_label = CLONE_VOICE_LABEL[args.backend]

    duration = info["duration"]
    print(f"Wrote {output} ({duration:.2f}s, target {TARGET_LUFS} LUFS)")
    if duration > MAX_SECONDS:
        print(
            f"WARNING: clip is {duration:.2f}s, over the {MAX_SECONDS:.0f}s cap. Shorten the script and rerun.",
            file=sys.stderr,
        )

    if not args.no_manifest:
        try:
            rel = output.relative_to(REPO_ROOT).as_posix()
        except ValueError:
            rel = str(output)
        upsert_manifest(
            Path(args.manifest),
            clip_id=args.id,
            clip_type=args.type,
            file_rel=rel,
            text=args.text,
            duration=duration,
            example=args.example,
            created=args.created,
            voice=voice_label,
        )
        print(f"Updated {args.manifest}")
    return 0 if duration <= MAX_SECONDS else 2


if __name__ == "__main__":
    raise SystemExit(main())
