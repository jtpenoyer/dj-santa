#!/usr/bin/env python3
"""Replay test for the pinned wake (tools/live_update.py --pin-slot), using dry run 3 telemetry.

Dry run 3 (clb-dryrun-3, Dec 7 2026): the wait-until worker anchored on the pre-show John Williams start and never
re-read telemetry after anchoring, and it added Cole's full 192 s although Cole is cut at the opener skip. It woke at
19:44:51.282 MST, ~56 s after the correct 19:43:55.

This test replays the recorded rows in ARRIVAL order (received_at) but times them by their own event time (`at`),
the way the fixed worker does: every re-check recomputes the wake from all rows that have arrived so far.
Expected: once Jingle Bell Rock's start has arrived (19:42:56), the wake is ~19:43:53.6; with Run Run Rudolph's own
start it is 19:43:55.3, i.e. 200 s before the 19:47:15.4 spot 3 fire.

Usage: python3 tools/replay_wake_test.py [--fixture rows.json]   (default reads Supabase dj_helper_events, anon key)
"""
from __future__ import annotations

import argparse
import datetime as dt
import json
import sys
from pathlib import Path
from types import SimpleNamespace

sys.path.insert(0, str(Path(__file__).resolve().parent))
import live_update as L  # noqa: E402

FIXTURE = Path(__file__).resolve().parent / "fixtures" / "dryrun3-clb-dryrun-3-events.json"
FIRE_ACTUAL = "19:47:15.410"      # spot_start slot 03 in dry run 3
OLD_WAKE = "19:44:51.282"         # what the unfixed worker did


def hms(t: dt.datetime) -> str:
    return t.strftime("%H:%M:%S.%f")[:-3]


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--fixture", default=None, help="optional JSON file of rows; default reads Supabase dj_helper_events (anon key)")
    a = ap.parse_args()
    if a.fixture:
        rows = json.loads(Path(a.fixture).read_text(encoding="utf-8"))
    else:
        rows = L.fetch_events("clb-dryrun-3")
    args = SimpleNamespace(ros="helper/run-of-show.dryrun.json", pin_slot="03", fire_lead=5.9,
                           pipeline=160.0, margin=40.0, event_key="clb-dryrun-3")
    tz = L.now().tzinfo
    arrivals = sorted((L.parse_when(r["received_at"]) for r in rows if r["kind"] in ("go_live", "track_change")))
    print(f"{'row arrived (received_at)':<26} {'wake computed':<14} basis")
    results = []
    last = None
    for arr in arrivals:
        seen = [r for r in rows if L.parse_when(r["received_at"]) <= arr]
        newest = [r for r in rows if r["kind"] == "track_change" and L.parse_when(r["received_at"]) == arr]
        name = newest[-1]["title"] if newest else "go_live"
        w, how = L.pinned_wake(args, seen)
        ws = hms(w) if w else "-"
        tag = "" if ws == last else "  <- retarget"
        last = ws
        print(f"{arr.astimezone(tz).strftime('%H:%M:%S.%f')[:-3]:<26} {ws:<14} {name[:34]}{tag}")
        if w:
            results.append((name, w))
    final_w, final_how = L.pinned_wake(args, rows)
    fire = L.parse_when(FIRE_ACTUAL, base=final_w)
    print()
    print(f"old worker (dry run 3)      wake {OLD_WAKE}")
    print(f"fixed, all rows             wake {hms(final_w)}  -- {final_how}")
    print(f"spot 3 actual fire          {FIRE_ACTUAL}; 200 s before = {hms(fire - dt.timedelta(seconds=200))}")
    jbr = [w for n, w in results if n.startswith("Jingle Bell Rock")]
    ok = True
    if not jbr or abs((jbr[-1] - L.parse_when("19:43:53.6", base=final_w)).total_seconds()) > 1.0:
        ok = False
        print("FAIL: wake after the Jingle Bell Rock row is not ~19:43:53.6")
    if abs((final_w - L.parse_when("19:43:55.3", base=final_w)).total_seconds()) > 1.0:
        ok = False
        print("FAIL: final wake is not ~19:43:55.3")
    # Cole must never contribute its full 192 s
    early = [w for n, w in results if n.startswith("Somewhere") or n.startswith("The Christmas")]
    for w in early:
        if w > L.parse_when("19:43:50", base=final_w):
            ok = False
            print("FAIL: early-anchor wake later than expected")
    print("REPLAY OK" if ok else "REPLAY FAILED")
    return 0 if ok else 1


if __name__ == "__main__":
    raise SystemExit(main())
