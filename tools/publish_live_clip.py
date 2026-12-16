#!/usr/bin/env python3
"""Publish a finished live DJ clip so the Windows autopilot plays it.

Takes an already-generated MP3 (this script never calls ElevenLabs or any TTS),
copies it into the repo as live/<event_key>/<slot>-<UTC stamp>.mp3, records its
size and SHA-256 in manifest.json's "live" list, and commits + pushes just those
two paths. After the push it waits until raw.githubusercontent.com serves the
file with the same SHA-256, then inserts a row into Supabase public.dj_live_clips
(anon key only). The helper polls Supabase every ~20 s (the GitHub manifest is a
slower fallback) and only plays clips whose event_key matches its config, whose
URL is under jtpenoyer/dj-santa and whose sha256 matches.

Progress lines for tools/live_update.py: "PUSHED <iso>", "RAW OK <iso>",
"SUPABASE ROW <id> <iso>".

Examples
  # standings clip for spot 7
  tools/publish_live_clip.py out/board.mp3 --slot 07
  # podium jump-in: plays at the very next gap, whatever was next
  tools/publish_live_clip.py out/first.mp3 --slot next
  # game over: final tease (spot 15). Helper plays it + sign-off, then stops.
  tools/publish_live_clip.py out/final.mp3 --slot 15 --final
  # try it without touching git
  tools/publish_live_clip.py out/board.mp3 --slot 03 --no-commit

See docs/autopilot.md for the schema and the timing contract.
"""
from __future__ import annotations

import argparse
import datetime as dt
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path
import urllib.request

sys.path.insert(0, str(Path(__file__).resolve().parent))
import dj_supabase  # noqa: E402

REPO = Path(__file__).resolve().parent.parent
DEFAULT_EVENT_KEY = os.environ.get("DJ_EVENT_KEY", "clb-2026-12-18")
SLOT_RE = re.compile(r"^(0[1-9]|1[0-5]|OT[1-9][0-9]?|next)$")
RAW_BASE = "https://raw.githubusercontent.com/jtpenoyer/dj-santa"


def stamp_now() -> str:
    return dt.datetime.now().astimezone().isoformat(timespec="milliseconds")


def wait_raw(url: str, sha: str, timeout_s: float) -> float:
    """Poll the exact raw URL (what the helper downloads) until it serves bytes with this sha256."""
    t0 = time.monotonic()
    last = ""
    while time.monotonic() - t0 < timeout_s:
        try:
            req = urllib.request.Request(url, headers={"User-Agent": "dj-santa-publish", "Cache-Control": "no-cache"})
            with urllib.request.urlopen(req, timeout=15) as r:
                body = r.read()
            got = hashlib.sha256(body).hexdigest()
            if got == sha:
                return time.monotonic() - t0
            last = f"sha mismatch ({got[:12]})"
        except Exception as e:  # 404 until the CDN has it
            last = str(e)
        time.sleep(2)
    raise RuntimeError(f"raw URL not serving the clip after {timeout_s:.0f}s: {last}")
KEY_RE = re.compile(r"^[A-Za-z0-9_.-]{3,64}$")


def sha256_of(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def probe_duration(path: Path) -> float | None:
    try:
        out = subprocess.run(
            ["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", str(path)],
            capture_output=True, text=True, timeout=20, check=True,
        ).stdout.strip()
        return round(float(out), 3)
    except Exception:
        return None


def git(repo: Path, *args: str, check: bool = True) -> subprocess.CompletedProcess:
    return subprocess.run(["git", "-C", str(repo), *args], capture_output=True, text=True, check=check)


def write_json_atomic(path: Path, data: dict) -> None:
    fd, tmp = tempfile.mkstemp(dir=str(path.parent), prefix=".manifest.", suffix=".tmp")
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        json.dump(data, f, indent=2, ensure_ascii=False)
        f.write("\n")
    os.replace(tmp, path)


def main() -> int:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("mp3", type=Path, help="Finished, post-processed MP3 (e.g. from generate_clip.py)")
    p.add_argument("--slot", required=True, help="01-15, OT1..OT99, or 'next' (podium jump-in)")
    p.add_argument("--event-key", default=DEFAULT_EVENT_KEY, help=f"Must match the helper's EventKey (default {DEFAULT_EVENT_KEY})")
    p.add_argument("--final", action="store_true", help="Game over: helper plays this clip + the sign-off, then stops")
    p.add_argument("--example", action="store_true", help="Mark as a made-up demo clip (helper plays it only if AllowExampleLeaderboard)")
    p.add_argument("--mode", choices=["duck", "pause"], default=None,
                   help="Override helper playback: duck (talk over the intro) or pause (default for live clips)")
    p.add_argument("--text", default="", help="Script text, stored for the post-mortem")
    p.add_argument("--combined-supersedes", default="",
                   help="Combined 1st+2nd bingo clip (Jeff pt376u): file name of the waiting 1st-bingo slot 'next' clip it replaces. "
                        "The published file is named next-c12-<that name without .mp3>-<stamp>.mp3; the helper drops it if that clip already played.")
    p.add_argument("--combined-variant", choices=["12", "23", "123"], default="12",
                   help="With --combined-supersedes: 12 = combined 1st+2nd (default), 23 = combined 2nd+3rd, 123 = combined 1st+2nd+3rd (Jeff t377u)")
    p.add_argument("--repo", type=Path, default=REPO)
    p.add_argument("--remote", default="origin")
    p.add_argument("--branch", default="main")
    p.add_argument("--raw-base", default="", help="Optional: write an absolute url, e.g. https://raw.githubusercontent.com/jtpenoyer/dj-santa/main")
    p.add_argument("--prune-other-events", action="store_true", help="Drop live entries whose event_key differs (files stay in git history)")
    p.add_argument("--no-commit", action="store_true", help="Update files only; no git commit/push")
    p.add_argument("--no-push", action="store_true", help="Commit but do not push")
    p.add_argument("--no-supabase", action="store_true", help="Skip the raw check + Supabase row (GitHub manifest only)")
    p.add_argument("--raw-timeout", type=float, default=180.0, help="Seconds to wait for raw.githubusercontent.com to serve the clip")
    a = p.parse_args()

    if not SLOT_RE.match(a.slot):
        sys.exit(f"bad --slot {a.slot!r}: use 01-15, OT1.., or next")
    if not KEY_RE.match(a.event_key):
        sys.exit(f"bad --event-key {a.event_key!r}")
    src = a.mp3.resolve()
    if not src.is_file() or src.stat().st_size < 1024:
        sys.exit(f"MP3 missing or too small: {src}")
    with src.open("rb") as f:
        head = f.read(3)
    if head != b"ID3" and not (head[0] == 0xFF and (head[1] & 0xE0) == 0xE0):
        sys.exit(f"{src} does not look like an MP3")

    repo = a.repo.resolve()
    manifest_path = repo / "manifest.json"
    now = dt.datetime.now(dt.timezone.utc).replace(microsecond=0)
    stamp = now.strftime("%Y%m%dT%H%M%SZ")
    tag = ""
    supersedes = str(getattr(a, "combined_supersedes", "") or "").strip()
    if supersedes:
        supersedes = Path(supersedes).name
        if a.slot != "next":
            sys.exit("--combined-supersedes is only for --slot next")
        variant = str(getattr(a, "combined_variant", "") or "12")
        if variant not in ("12", "23", "123"):
            sys.exit(f"--combined-variant must be 12, 23 or 123 (got {variant!r})")
        plain = re.match(r"^next-\d{8}T\d{6}Z(-\d+)?\.mp3$", supersedes)
        c12 = re.match(r"^next-c12-next-\d{8}T\d{6}Z(-\d+)?--\d{8}T\d{6}Z(-\d+)?\.mp3$", supersedes)
        if not (plain or (variant == "123" and c12)):
            sys.exit(f"--combined-supersedes must be the waiting clip file name, e.g. next-20261218T201500Z.mp3 "
                     f"(variant 123 may also replace a waiting next-c12-... clip) (got {supersedes!r})")
        tag = f"c{variant}-" + supersedes[:-4] + "--"
    rel = f"live/{a.event_key}/{a.slot}-{tag}{stamp}.mp3"
    dest = repo / rel
    n = 2
    while dest.exists():  # two clips for one slot in the same second
        rel = f"live/{a.event_key}/{a.slot}-{stamp}-{n}.mp3"
        dest = repo / rel
        n += 1
    dest.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(src, dest)

    entry = {
        "slot": a.slot,
        "event_key": a.event_key,
        "file": rel,
        "size": dest.stat().st_size,
        "sha256": sha256_of(dest),
        "created_at": now.isoformat().replace("+00:00", "Z"),
        "final": bool(a.final),
        "example": bool(a.example),
    }
    if a.mode:
        entry["mode"] = a.mode
    if a.raw_base:
        entry["url"] = a.raw_base.rstrip("/") + "/" + rel
    dur = probe_duration(dest)
    if dur is not None:
        entry["duration"] = dur
    if a.text:
        entry["text"] = a.text

    manifest = json.loads(manifest_path.read_text(encoding="utf-8")) if manifest_path.exists() else {"clips": []}
    if manifest.get("event_key") != a.event_key:
        manifest["final"] = False  # new night: never inherit last night's game-over flag
    manifest["event_key"] = a.event_key
    live = list(manifest.get("live", []))
    if a.prune_other_events:
        live = [e for e in live if e.get("event_key") == a.event_key]
    live.append(entry)
    manifest["live"] = live
    if a.final:
        manifest["final"] = True
    manifest.setdefault("final", False)
    manifest["updated"] = entry["created_at"]
    write_json_atomic(manifest_path, manifest)
    print(json.dumps(entry, indent=2))

    if a.no_commit:
        print(f"Updated {rel} and manifest.json (no commit).")
        return 0

    paths = [rel, "manifest.json"]
    git(repo, "add", "--", *paths)
    msg = f"Live clip {a.slot} ({a.event_key}){' FINAL' if a.final else ''}"
    # Commit only these paths, even if other files are staged or modified.
    git(repo, "commit", "-m", msg, "--only", "--", *paths)
    sha = git(repo, "rev-parse", "--short", "HEAD").stdout.strip()
    print(f"Committed {sha}: {msg}")
    if a.no_push:
        return 0

    for attempt in range(1, 4):
        r = git(repo, "push", a.remote, f"HEAD:{a.branch}", check=False)
        if r.returncode == 0:
            print(f"Pushed {sha} to {a.remote}/{a.branch} at {time.strftime('%H:%M:%S')}.")
            print(f"PUSHED {stamp_now()}", flush=True)
            if a.no_supabase:
                return 0
            raw_url = f"{RAW_BASE}/{a.branch}/{rel}"
            try:
                took = wait_raw(raw_url, entry["sha256"], a.raw_timeout)
                print(f"RAW OK {stamp_now()} ({took:.1f}s after push) {raw_url}", flush=True)
            except Exception as e:
                print(f"RAW CHECK FAILED: {e}. No Supabase row; the helper can still find it via the GitHub manifest fallback.", file=sys.stderr)
                return 3
            try:
                row = dj_supabase.insert_live_clip(a.event_key, a.slot, raw_url, entry["sha256"], entry["size"], entry.get("duration"))
                print(f"SUPABASE ROW {row.get('id')} {stamp_now()} created_at={row.get('created_at')}", flush=True)
            except Exception as e:
                print(f"SUPABASE INSERT FAILED: {e}. The helper can still find it via the GitHub manifest fallback (slower).", file=sys.stderr)
                return 4
            return 0
        print(f"push attempt {attempt} failed: {r.stderr.strip()}", file=sys.stderr)
        git(repo, "pull", "--rebase", "--autostash", a.remote, a.branch, check=False)
        time.sleep(2 * attempt)
    print("PUSH FAILED. The clip is committed locally; fix git and push before the slot.", file=sys.stderr)
    return 2


if __name__ == "__main__":
    raise SystemExit(main())
