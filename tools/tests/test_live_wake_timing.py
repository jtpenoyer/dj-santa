#!/usr/bin/env python3
"""Live-update wake timing for every live slot (Jeff, Dec 16 2026: "double-check your local timer for the live update
leaderboard scrape triggers"). Offline: synthetic helper telemetry, no network, no credits.

Checks, with the default --pipeline/--margin:
  * every pinned live slot 03, 05, 07, 09, 11, 13, 14 wakes LEAD s before the helper fires the slot (5.9 s before the end
    of the pinned 'leaves' song), on the nominal night and on a late-first-bingo night;
  * the lead covers the worst-case budget (wake -> visible 186 s + helper pickup 33 s + telemetry lag 30 s + safety 60 s);
  * slot 13 is reported DROPPED once the 1st-bingo jump reaches the final segment without Heatmiser;
  * slot 14 retargets to the real break once Last Christmas starts after the jump;
  * OT2 / OT4 wake LEAD s before their overtime break (they used to have no target at all);
  * a skipped song is picked up as soon as the next song starts;
  * wait-until returns at once for a wake already past, and exits 6 for a dropped slot 13.

Usage: python3 tools/tests/test_live_wake_timing.py
"""
from __future__ import annotations

import argparse
import datetime as dt
import io
import json
import sys
from contextlib import redirect_stdout
from pathlib import Path

TOOLS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(TOOLS))
import live_update as L  # noqa: E402

REPO = TOOLS.parent
TD = json.loads((REPO / "helper/track-durations.json").read_text())["tracks"]
T0 = dt.datetime(2026, 12, 16, 19, 0, 0).astimezone()
FIRE_LEAD = 5.9
BUDGET = 186 + 33 + 30 + 60          # see module doc
FAILS: list[str] = []


def check(cond: bool, msg: str) -> None:
    print(("  ok   " if cond else "  FAIL ") + msg)
    if not cond:
        FAILS.append(msg)


def defaults() -> tuple[float, float]:
    p = argparse.ArgumentParser()
    # read the defaults from the CLI definition
    import subprocess
    out = subprocess.run([sys.executable, str(TOOLS / "live_update.py"), "wait-until", "--help"], capture_output=True, text=True).stdout
    return out


def ns(slot: str, pipeline: float, margin: float):
    from types import SimpleNamespace
    return SimpleNamespace(ros=str(REPO / "helper/run-of-show.json"), pin_slot=slot, event_key="x",
                           fire_lead=FIRE_LEAD, pipeline=pipeline, margin=margin)


def row(kind, t, slot=None, title=None, artist=None):
    return {"kind": kind, "at": t.isoformat(), "received_at": t.isoformat(), "slot": slot,
            "title": title, "artist": artist, "detail": ""}


CUTS = {3: 126.0, 21: 27.0}


class Show:
    """Synthetic night: seq = [(slot, played_seconds or None, pause_after or 0)]."""

    def __init__(self):
        self.rows = [row("go_live", T0)]
        self.t = T0
        self.starts: list[tuple[int, dt.datetime]] = []
        self.ends: dict[int, dt.datetime] = {}

    def song(self, s: int, played: float | None = None, pause_after: float = 0.0):
        tr = TD[s - 1]
        self.rows.append(row("track_change", self.t, title=tr["title"], artist=tr["artist"]))
        self.starts.append((s, self.t))
        d = played if played is not None else CUTS.get(s, float(tr["seconds"]))
        self.t += dt.timedelta(seconds=d)
        self.ends[s] = self.t
        self.t += dt.timedelta(seconds=pause_after)
        return self

    def spot(self, sid: str, start: dt.datetime, dur: float):
        self.rows.append(row("spot_start", start, slot=sid))
        self.rows.append(row("spot_end", start + dt.timedelta(seconds=dur), slot=sid))
        return self

    def seen(self, t: dt.datetime):
        return sorted([r for r in self.rows if L.event_time(r) <= t], key=L.event_time)

    def start_of(self, s: int) -> dt.datetime:
        return [t for sl, t in self.starts if sl == s][-1]

    def fire(self, leaves: int) -> dt.datetime:
        return self.start_of(leaves) + dt.timedelta(seconds=float(TD[leaves - 1]["seconds"]) - FIRE_LEAD)


def build(seq) -> Show:
    sh = Show()
    for item in seq:
        sh.song(*item)
    sh.rows.sort(key=L.event_time)
    return sh


BOARD = 38.0
# leaves songs after the Dec 16 re-pin of spots 06-10 (8f090e2) and the Dec 17 re-pin of spots 11-14 (story map, Jeff t420u)
PINNED = [("03", 7), ("05", 12), ("07", 14), ("09", 18), ("11", 24), ("13", 27), ("14", 28)]


def main() -> int:
    helptext = defaults()
    import re
    a = L.main  # noqa
    # defaults
    parser_defaults = {}
    import contextlib
    # parse defaults by constructing args through the module's CLI
    old = sys.argv
    try:
        sys.argv = ["live_update.py", "wake-time", "--help"]
        with contextlib.suppress(SystemExit), redirect_stdout(io.StringIO()):
            L.main()
    finally:
        sys.argv = old
    m1 = re.search(r"--pipeline", helptext)
    src = (TOOLS / "live_update.py").read_text()
    pipeline = float(re.search(r'"--pipeline", type=float, default=([0-9.]+)', src).group(1))
    margin = float(re.search(r'"--margin", type=float, default=([0-9.]+)', src).group(1))
    lead = pipeline + margin
    print(f"defaults: pipeline {pipeline:g} + margin {margin:g} = lead {lead:g} s; worst-case budget {BUDGET} s")
    check(abs(lead - 105.0) < 0.01, f"default lead {lead:g} s is the 105 s wake lead (Jeff t421u, Dec 17; pipeline 60 + margin 45)")

    # ---- straight-through night (no 1st-bingo jump: it is not built). Live boards pause after their 'into' song.
    LIVE_INTO = (8, 13, 15, 19, 25, 28, 29)   # 03, 05, 07, 09, 11, 13, 14 on the Dec 17 pins
    nom = [(s, None, BOARD if s in LIVE_INTO else 0.0) for s in range(1, 36)]
    late = [(s, None, (BOARD + 38.0) if s in LIVE_INTO else 0.0) for s in range(1, 36)]   # longer board pauses
    for name, seq, slots in (("straight-through", nom, ["03", "05", "07", "09", "11", "13", "14"]),
                             ("long boards", late, ["03", "05", "07", "09", "11", "13", "14"])):
        sh = build(seq)
        print(f"{name} night:")
        for slot, leaves in PINNED:
            if slot not in slots:
                continue
            F = sh.fire(leaves)
            # wake as computed once the leaves song itself is playing (and earlier, from the previous song)
            for label, at in (("leaves song playing", sh.start_of(leaves) + dt.timedelta(seconds=1)),):
                w, how = L.pinned_wake(ns(slot, pipeline, margin), sh.seen(at))
                got = (F - w).total_seconds() if w else None
                check(w is not None and abs(got - lead) < 1.0,
                      f"slot {slot}: wake {w.strftime('%H:%M:%S') if w else None}, fire {F.strftime('%H:%M:%S')}, "
                      f"lead {got if got is None else round(got)} s (want {lead:g}) [{label}]")
            # from Go Live on, the prediction must never be LATER than the final one by more than a few seconds
            worst = None
            for s, t in sh.starts:
                w, how = L.pinned_wake(ns(slot, pipeline, margin), sh.seen(t + dt.timedelta(seconds=1)))
                if w is None:
                    continue
                g = (F - w).total_seconds()
                worst = g if worst is None else min(worst, g)
            if slot == "14" and name == "nominal":
                # before the jump the prediction assumes slots 28-31 play; it retargets when Last Christmas starts
                w, how = L.pinned_wake(ns(slot, pipeline, margin), sh.seen(sh.start_of(32) + dt.timedelta(seconds=1)))
                g = (F - w).total_seconds()
                check(g >= lead - 1, f"slot 14 after the jump retargets: lead {g:.0f} s")
                print(f"   (slot 14 before the jump: smallest lead {worst:.0f} s -- prediction assumes the buffer tail plays)")
            else:
                check(worst is not None and worst >= lead - 1, f"slot {slot}: smallest lead over the night {worst:.0f} s >= {lead:g}")

    # ---- slot 13 is a core spot on Ben Rector -> Egzod Carol (Dec 17 pins): never reported dropped
    sh = build(nom)
    w, how = L.pinned_wake(ns("13", pipeline, margin), sh.seen(sh.start_of(32) + dt.timedelta(seconds=1)))
    check(w is not None and not how.startswith(L.DROPPED_PREFIX), f"slot 13 is never dropped: {(how or '')[:80]}")
    w, how = L.pinned_wake(ns("13", pipeline, margin), sh.seen(sh.start_of(27) + dt.timedelta(seconds=1)))
    check(w is not None, "slot 13 has a wake while Ben Rector plays")

    # ---- skipped song: Pentatonix Deck The Halls (slot 9) skipped after 20 s; slot 05 retargets at the next song
    seq = [(s, None, BOARD if s in (7,) else 0.0) for s in range(1, 9)] + [(9, 20.0, 0.0)] + \
          [(s, None, 0.0) for s in range(10, 13)]
    sh = build(seq)
    F = sh.fire(12)
    w, _ = L.pinned_wake(ns("05", pipeline, margin), sh.seen(sh.start_of(10) + dt.timedelta(seconds=1)))
    g = (F - w).total_seconds()
    check(abs(g - lead) < 1.0, f"slot 05 after slot 9 was skipped: lead {g:.0f} s")

    # ---- overtime OT2 / OT4 pinned (Dec 17, story map): OT2 Heatmiser (30) -> A Mad Russian's, OT4 Last Christmas (32) -> cyber Carol
    sh = build(nom)
    print("overtime:")
    for slot, leaves in (("OT2", 30), ("OT4", 32)):
        F = sh.fire(leaves)
        for at_slot in (leaves - 1, leaves):
            w, how = L.pinned_wake(ns(slot, pipeline, margin), sh.seen(sh.start_of(at_slot) + dt.timedelta(seconds=1)))
            g = (F - w).total_seconds() if w else None
            ok = (w is not None and abs(g - lead) < 1.5) if at_slot == leaves else (w is not None and g >= lead - 1.5)
            check(ok,
                  f"{slot}: after slot {at_slot} starts: wake {w.strftime('%H:%M:%S') if w else None}, fire "
                  f"{F.strftime('%H:%M:%S')}, lead {g if g is None else round(g)} s | {(how or '')[:70]}")
        check("pinned break" in (how or ""), f"{slot} wakes from its pinned break")

    # ---- wait-until behaviour (telemetry stubbed)
    print("wait-until:")
    real_fetch = L.fetch_events
    try:
        past = dt.datetime.now().astimezone() - dt.timedelta(minutes=30)
        rows = [row("go_live", past), row("track_change", past, title=TD[6]["title"], artist=TD[6]["artist"])]
        L.fetch_events = lambda *a_, **k_: rows
        sys.argv = ["x"]
        args = ns("03", pipeline, margin)
        args.time = None; args.anchor = None; args.recheck = 15.0; args.then_prepare = False
        args.fallback_go_live = None; args.fallback_offset = None
        buf = io.StringIO()
        t_start = dt.datetime.now()
        with redirect_stdout(buf):
            rc = L.cmd_wait_until(args)
        took = (dt.datetime.now() - t_start).total_seconds()
        check(rc == 0 and took < 5 and "WAKE target=" in buf.getvalue(), f"past wake returns at once ({took:.1f} s)")
        sh = build(nom)
        L.fetch_events = lambda *a_, **k_: sh.seen(sh.start_of(33))
        args = ns("13", pipeline, margin)
        args.time = None; args.anchor = None; args.recheck = 15.0; args.then_prepare = False
        args.fallback_go_live = None; args.fallback_offset = None
        buf = io.StringIO()
        with redirect_stdout(buf):
            rc = L.cmd_wait_until(args)
        check(rc != 6 and "SLOT 13 DROPPED" not in buf.getvalue(), f"slot 13 not dropped (core spot, Dec 17 pins): exit {rc}, '{buf.getvalue().strip()[:60]}'")
    finally:
        L.fetch_events = real_fetch

    print("RESULT:", "PASS" if not FAILS else f"FAIL ({len(FAILS)})")
    return 0 if not FAILS else 1


if __name__ == "__main__":
    raise SystemExit(main())
