#!/usr/bin/env python3
"""Purge the live clips of ONE rehearsal / dry-run event key (Jeff t367u: purge the stale lives after the dress rehearsal).

Scoped strictly to the given --event-key:
  * refuses the night key clb-2026-12-18 unless the separate flag --purge-night-key-after-rehearsal is given
    (only for the option where the rehearsal itself ran on the real night key), and refuses anything that is not a
    rehearsal/dry-run/desk-test key
  * git: removes live/<event_key>/ and that key's entries from manifest.json's "live" list; if manifest.json's
    top-level event_key is this key, it is reset to clb-2026-12-18 with final=false (the night value); a night-key
    purge keeps the top-level key and only resets final=false
  * Supabase: lists the dj_live_clips (and dj_helper_events) rows for the key with the public anon key. The anon role
    has SELECT and INSERT only (no DELETE grant or policy), so rows can NOT be deleted from the box. They are harmless
    once the key is retired: the night helper only reads rows whose event_key equals its own EventKey. To delete them
    anyway, run the printed SQL in the Supabase SQL editor (dashboard), or through an admin connector.
  * never touches the bingo leaderboard (reports/board); rehearsal bingo data lives in its own bingo event and is
    removed with the organizer's "wipe event" in the generator, if wanted.

Dry run by default (shows what would change). --apply makes the git changes; --commit commits them (only those paths);
--push also pushes to origin main (only after Jeff OKs it).

  python3 tools/purge_live.py --event-key clb-rehearsal-1
  python3 tools/purge_live.py --event-key clb-rehearsal-1 --apply --commit
"""
from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

REPO = Path(__file__).resolve().parent.parent
NIGHT_KEY = "clb-2026-12-18"
KEY_RE = re.compile(r"^[A-Za-z0-9_-]{3,64}$")
PURGEABLE_RE = re.compile(r"^(clb-rehearsal-[0-9]+|clb-dryrun-[0-9]+|desk-test)$")


def git(*args: str, check: bool = True) -> subprocess.CompletedProcess:
    r = subprocess.run(["git", *args], cwd=REPO, text=True, capture_output=True)
    if check and r.returncode:
        sys.exit(f"git {' '.join(args)} failed: {r.stderr.strip()}")
    return r


def check_key(key: str, allow_night: bool = False) -> None:
    if key == NIGHT_KEY:
        if not allow_night:
            sys.exit(f"REFUSED: {key} is the bingo-night event key. Purging it needs the separate flag "
                     "--purge-night-key-after-rehearsal (only if the rehearsal ran on the real night key), and never on Dec 18.")
        print(f"WARNING: purging the NIGHT key {key} because --purge-night-key-after-rehearsal was given.")
        return
    if not KEY_RE.match(key) or not PURGEABLE_RE.match(key):
        sys.exit(f"REFUSED: {key!r} is not a rehearsal/dry-run key (allowed: clb-rehearsal-N, clb-dryrun-N, desk-test).")


def supabase_rows(key: str) -> None:
    try:
        import dj_supabase
    except Exception as e:  # pragma: no cover
        print(f"Supabase check skipped: {e}")
        return
    try:
        rows = dj_supabase.live_clips(key, limit=500)
        print(f"Supabase dj_live_clips rows for {key}: {len(rows)}")
        for r in rows:
            print(f"  id {r.get('id')} slot {r.get('slot')} created {r.get('created_at')} {r.get('url')}")
    except Exception as e:
        print(f"Supabase dj_live_clips read failed: {e}")
    try:
        ev = dj_supabase.helper_events(key, limit=5000)
        print(f"Supabase dj_helper_events (telemetry) rows for {key}: {len(ev)} (kept unless deleted in the dashboard; harmless)")
    except Exception as e:
        print(f"Supabase dj_helper_events read failed: {e}")
    print("anon key = SELECT/INSERT only, so this script cannot delete Supabase rows. Optional dashboard SQL:")
    print(f"  delete from public.dj_live_clips where event_key = '{key}';")
    print(f"  delete from public.dj_helper_events where event_key = '{key}';")


def main() -> int:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--event-key", required=True)
    p.add_argument("--apply", action="store_true", help="make the git changes (default: show only)")
    p.add_argument("--commit", action="store_true", help="commit the purge (implies --apply)")
    p.add_argument("--push", action="store_true", help="push the commit to origin main (implies --commit; Jeff's OK first)")
    p.add_argument("--no-supabase", action="store_true")
    p.add_argument("--purge-night-key-after-rehearsal", action="store_true",
                   help="explicitly allow --event-key clb-2026-12-18 (rehearsal ran on the real night key); refused otherwise")
    a = p.parse_args()
    key = a.event_key.strip()
    check_key(key, a.purge_night_key_after_rehearsal)
    if a.purge_night_key_after_rehearsal and key != NIGHT_KEY:
        sys.exit("--purge-night-key-after-rehearsal only applies to --event-key clb-2026-12-18.")
    apply = a.apply or a.commit or a.push

    branch = git("rev-parse", "--abbrev-ref", "HEAD").stdout.strip()
    live_dir = REPO / "live" / key
    files = sorted(x.relative_to(REPO).as_posix() for x in live_dir.glob("*")) if live_dir.is_dir() else []
    mpath = REPO / "manifest.json"
    manifest = json.loads(mpath.read_text(encoding="utf-8"))
    entries = [e for e in manifest.get("live", []) if e.get("event_key") == key]
    top = manifest.get("event_key") == key
    print(f"Purge scope: event_key {key} (repo {REPO}, branch {branch})")
    print(f"  live/{key}/: {len(files)} file(s)" + (": " + ", ".join(files) if files else ""))
    print(f"  manifest.json live entries for {key}: {len(entries)}")
    night_final = key == NIGHT_KEY and bool(manifest.get("final"))
    print(f"  manifest.json top-level event_key is {key}: {top}" + (
        " -> final=false" if night_final else (f" -> reset to {NIGHT_KEY}, final=false" if top and key != NIGHT_KEY else "")))
    if not a.no_supabase:
        supabase_rows(key)
    if not apply:
        print("DRY RUN: nothing changed. Add --apply to remove the files and manifest entries.")
        return 0

    if files or live_dir.is_dir():
        git("rm", "-r", "-q", "-f", "--ignore-unmatch", "--", f"live/{key}")
        if live_dir.is_dir():
            for x in live_dir.glob("*"):
                x.unlink()
            live_dir.rmdir()
    if entries or top or night_final:
        manifest["live"] = [e for e in manifest.get("live", []) if e.get("event_key") != key]
        if top and key != NIGHT_KEY:
            manifest["event_key"] = NIGHT_KEY
        if top or night_final:
            manifest["final"] = False
        mpath.write_text(json.dumps(manifest, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
        git("add", "--", "manifest.json")
    print("Applied: git files and manifest entries for", key, "removed.")
    if a.commit or a.push:
        staged = git("diff", "--cached", "--name-only").stdout.split()
        if not staged:
            print("Nothing to commit.")
            return 0
        ident = []
        if git("config", "user.email", check=False).returncode != 0 or not git("config", "user.email", check=False).stdout.strip():
            ident = ["-c", "user.name=jtpenoyer", "-c", "user.email=362148414+jtpenoyer@users.noreply.github.com"]
        git(*ident, "commit", "-q", "--only", "-m", f"Purge live clips for {key}", "--", *staged)
        print("Committed", git("rev-parse", "--short", "HEAD").stdout.strip(), ":", ", ".join(staged))
        if a.push:
            r = git("push", "origin", "HEAD:main", check=False)
            print("Pushed to origin/main." if r.returncode == 0 else f"PUSH FAILED: {r.stderr.strip()}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
