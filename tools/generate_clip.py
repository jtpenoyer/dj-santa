#!/usr/bin/env python3
"""Turn a short DJ Santa script into a processed MP3 and update manifest.json.

Designed to run on the build machine (Linux or macOS) with edge-tts and ffmpeg.
Not needed on the Windows PC that plays the clips.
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
DEFAULT_VOICE = "en-US-GuyNeural"
# Slightly slower and lower at the TTS stage, then a mild extra pitch-down in ffmpeg.
DEFAULT_RATE = "-8%"
DEFAULT_PITCH = "-8Hz"
PITCH_RATIO = 0.917  # ~1.5 semitones down
TARGET_LUFS = -16.0
MAX_SECONDS = 20.0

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


def process_audio(src: Path, dest: Path) -> dict:
    rate = probe_sample_rate(src)
    atempo = 1.0 / PITCH_RATIO
    # atempo must stay in 0.5–2.0; our ratio is ~1.09.
    pitch_filter = (
        f"asetrate={rate}*{PITCH_RATIO},aresample=44100,atempo={atempo:.6f},"
        "aecho=0.8:0.88:40|80:0.25|0.12"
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
        "voice": DEFAULT_VOICE,
    }
    if existing:
        clips = [entry if c.get("id") == clip_id else c for c in clips]
    else:
        clips.append(entry)
    manifest["clips"] = clips
    manifest["updated"] = iso_now()
    manifest_path.write_text(json.dumps(manifest, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")


def main() -> int:
    parser = argparse.ArgumentParser(description="Generate a DJ Santa MP3 and upsert manifest.json")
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
    parser.add_argument("--voice", default=DEFAULT_VOICE)
    parser.add_argument("--rate", default=DEFAULT_RATE)
    parser.add_argument("--pitch", default=DEFAULT_PITCH)
    parser.add_argument("--example", action="store_true", help="Mark as an example (not live standings)")
    parser.add_argument(
        "--created",
        default=None,
        help="ISO-8601 created timestamp (UTC). Leaderboard clips expire ~10 minutes after this.",
    )
    parser.add_argument("--no-manifest", action="store_true")
    args = parser.parse_args()

    output = Path(args.output)
    if not output.is_absolute():
        output = (REPO_ROOT / output).resolve()

    with tempfile.TemporaryDirectory(prefix="dj-santa-") as tmp:
        raw = Path(tmp) / "raw.mp3"
        tts_to_mp3(args.text, raw, args.voice, args.rate, args.pitch)
        info = process_audio(raw, output)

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
        )
        print(f"Updated {args.manifest}")
    return 0 if duration <= MAX_SECONDS else 2


if __name__ == "__main__":
    raise SystemExit(main())
