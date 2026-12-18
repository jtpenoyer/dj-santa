#!/usr/bin/env python3
"""Night-of live board pipeline + wake-to-GitHub benchmark (spends NO ElevenLabs credits).

Two phases around the one TTS call that the agent makes through the ElevenLabs MCP:

  prepare  wake -> read the leaderboard (Supabase anon key, test=false) -> pick the
           Act middle per docs/run-of-show.md -> print the exact marked text, its billed
           length, and the exact MCP call to make.
  (agent)  creative_generate_speech(...) with generations_count 1, poll, download.
  publish  level the TTS mp3 (dry: highpass 70 + two-pass loudnorm -16 LUFS, TP -1.8,
           mono 44.1 kHz, 192k, matched to the pre-recorded lead-in) -> publish it with
           tools/publish_live_clip.py (slot, event key): git push -> raw URL serves the
           same sha256 -> Supabase dj_live_clips row -> confirm the row is visible with
           the anon key (exactly what the helper polls every ~20 s) -> benchmark totals.

Timing (no scheduler routines; see docs/dryrun-2.md):
  events     read the helper's telemetry rows (dj_helper_events): track starts, spots,
             clips seen/played, sync errors, last heartbeat.
  wake-time  compute a wake time from a REAL track start: N s after track X started, or
             M s before track X's predicted end (duration table), with a Go Live offset
             fallback when telemetry is missing. With --pin-slot NN the wake is computed from
             the slot's PINNED song break in the run-of-show file (see below), not from gap math.
  wait-until sleep on the box until a wall-clock time (or an anchor as above, re-checked
             while waiting), print the drift, optionally run prepare right away.

Pinned breaks (Jeff t182u, Dec 7 2026): every spot fires at a fixed planned song break (helper/run-of-show*.json
"breaks": leaves song -> ducks into song). `--pin-slot 03` reads that slot's first break, finds the latest real
track start in the telemetry at or before the 'leaves' song (title AND artist, table slot order), adds the table
durations from that song through the 'leaves' song to get its predicted end (a finished song counts its actual
played length from the next song's start; a cut song such as Cole's opener uses an as-played estimate), subtracts the helper's early start
(--fire-lead, default 5.9 s) to get the fire time F, and wakes at F - --pipeline (default 200 s, wake -> visible to
the helper) - --margin (default 45 s: helper sync pickup + safety). Dec 16 2026 timer check: the worst-case budget
from wake to the helper's last sync before a slot is about 309 s, so the default lead was 310 s (was 200 s before).
Dec 17 2026 (Jeff t421u): the 105 s lead (--pipeline 60 --margin 45) worked great in the rehearsal, so it is now the
default (pipeline 60 + margin 45 = 105 s) without CLI flags.

Other pin-slot cases (Dec 16 2026):
  OT2 / OT4   overtime live boards have no pinned break: they fire at the next song break once 2 songs have played
              since the previous spot (OT1 / OT3). --pin-slot OT2 wakes from OT1's spot_start in the telemetry plus the
              songs that follow it (was: no target, wait-until hung forever).
  slot 13     on_miss 'skip': when the 1st-bingo jump (or a skip) passes Heatmiser, spot 13 is dropped. wait-until
              then prints 'SLOT 13 DROPPED' and exits with code 6 instead of waiting for a wake after slot 14.
  slot 14     before the 1st-bingo jump the prediction assumes the buffer tail (slots 28-31) plays, so it is late;
              once Last Christmas (slot 32) starts it retargets. Start the slot-14 wait only after slot 13 is done
              or dropped, or pass --fallback-offset so a not-yet-anchored wait has a target.

Every phase appends timestamped lines to the benchmark log (default
docs/benchmarks/<run>.log): wake, board read, text ready, TTS requested, TTS returned,
mixed, push done, visible on GitHub (raw), supabase row, visible to helper (supabase).

Examples (dry run 3; spot 3 is pinned to Run Run Rudolph -> Holly Jolly Christmas):
  python3 tools/live_update.py events     --event-key clb-dryrun-5
  python3 tools/live_update.py wake-time  --event-key clb-dryrun-5 --pin-slot 03
  python3 tools/live_update.py wait-until --event-key clb-dryrun-5 --pin-slot 03 \
          --fallback-go-live 23:19:00 --fallback-offset 11:00 \
          --then-prepare --run dryrun-5 --slot 03 --fresh
  python3 tools/live_update.py prepare --run dryrun-5 --slot 03 --event-key clb-dryrun-5
  python3 tools/live_update.py mark    --run dryrun-5 --step "TTS requested"
  python3 tools/live_update.py publish --run dryrun-5 --slot 03 --event-key clb-dryrun-5 \
          --url '<master_url from creative_get_flow_run_status>'
  python3 tools/live_update.py totals  --run dryrun-5

Read-only on Supabase: the public anon key only (env SUPABASE_ANON_KEY, else the public
value shipped in the bingo site's board-config.js). Never the service-role key.
Never declares a winner; numbers are spoken as words; "last I checked".
"""
from __future__ import annotations

import argparse
import datetime as dt
import json
import os
import re
import shutil
import subprocess
import sys
import time
import urllib.parse
import urllib.request
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import dj_supabase  # noqa: E402

REPO = Path(__file__).resolve().parent.parent
WORK = Path(os.environ.get("DJ_LIVE_WORK", "/workspace/dj-santa-work/live"))
SUPABASE_URL = os.environ.get("SUPABASE_URL", "https://kyzbktbicjmxcgkcdrvh.supabase.co")
BOARD_CONFIG = Path(os.environ.get("BOARD_CONFIG_JS", "/workspace/christmas-bingo/board-config.js"))
DEFAULT_EVENT_NAME = "2026 Penoyer Family Christmas Lights"
GITHUB_REPO = "jtpenoyer/dj-santa"
BRANCH = "main"
VOICE_ID = "SA7eD52NRr8WAehitVt1"   # Tyler Cruz
MODEL_ID = "eleven_v4"   # Jeff t365u: bingo-night live spots use eleven_v4 (same voice, generations_count 1)
EXCLUDED_CARD_IDS = {"B5SUM", "YJQUF"}
EXCLUDED_TEAMS = {"jeff test", "kat test"}
# Jeff (Dec 16 2026): raise the live-line limit (was 220) rather than shorten the big-mover add-ons A1-7/A3-6:
# "The line can run a bit long as long as the bed continues to play beneath it." 394 is the smallest value that lets
# the add-on fit the longest A1/A2/A3 line (A3-5 tie, 249 chars with the long test names and twenty-three squares)
# plus the longest add-on (132): 249 + 1 + 132 = 382 <= 394 - 12 (the add-on check below reserves 12 for the outro).
MAX_LIVE_CHARS = 394

# Pre-recorded lead-ins (plain text, for the live-character rule) and outros, per docs/run-of-show.md.
LEADINS = {
    "03": "Santa's still knocking. He says locking him out is a naughty-list offense. Fake NEWS!",
    "05": "Naughty list update: Santa made it official. I'm on it... in pencil. Pencil ERASES!",
    "07": "Santa called Mrs. Claus. Told her I wouldn't play Silent Night. Apparently she said she'd handle it. Not worried. OK... mildly worried.",
    "09": "Naughty list: pencil to PEN. Rude. Accurate. Santa's eyeing my playlist.",
}
OUTROS = {"03": "Jingle UP!", "05": "Back to it!", "07": "Music, quick!", "09": "Jingle UP!"}
LEADIN_FILES = {"03": REPO / "clips/final/spot-03-leadin.mp3"}

# Marked-up middles (docs/run-of-show.md, Live middle templates).
T = {
    # Act 1 (spots 3 and 5): approved Dec 7, 2026 (Jeff t207u-t209u), not recorded. No "Last I checked" opener.
    "A1-1": "Bingo update! On the latest board, {leader_team} leads with {leader_marked}. {open_spots} still up for grabs. I smell competition... [mischievously] smells like cookies.",
    "A1-2": "Lights must be bright out there! {leader_team} is posting some big numbers, but {runner_up} isn't taking it sitting down. Just {gap} back, last I peeked. [excited] Drama!",
    "A1-3": "Checking the board... as of my last peek, {leader_team} and {runner_up} are {gap} apart. {open_spots} still up for grabs. [excited] I LOVE it here.",
    "A1-4": "It's a sprint to the podium, with {leader_team} way out front at {leader_marked}. {open_spots} still up for grabs. [mischievously] Pending North Pole review!",
    "A1-5": "Let's check our leaderboard! Last I checked, {tied_teams} are tied at {tied_marked}. They're hitched up like reindeer... [mischievously] Even Rudolph can't see who's winning.",
    "A1-6": "Bingo update! {close_team} is {needed_to_win} from bingo on the latest board! {open_spots} still up for grabs. [excited] No celebrating YET!",
    "A1-7": "Big mover: {big_mover} just jumped {big_mover_gain} squares. That's not a comeback... [excited] that's a sequel.",
    "A2-1": "Bingo update! Last I checked, {leader_team} has {leader_marked}. {open_spots} still up for grabs. The mix is rising... [excited] and so is this race!",
    "A2-2": "Lights must be bright out there! Last I checked, {close_team} is {needed_to_win} from bingo! {open_spots} still up for grabs. [excited] Heat's going UP!",
    "A2-3": "It's a sprint to the podium! Last I checked, {leader_team} is way out front with {leader_marked}. {open_spots} still up for grabs. Pending North Pole review... [excited] and the heat is ON!",
    "A3-1": "Checking the board... {leader_team} has {leader_marked}, and {runner_up} is {gap} back! {open_spots} still up for grabs! [excited] Roof's SHAKING!",
    "A3-2": "Let's check our leaderboard! {close_team} is {needed_to_win} from bingo! {open_spots} still up for grabs! Cards up... [nervous] do NOT blink!",
    "A3-3": "CODE RED! {close_team} needs just {needed_to_win}! {open_spots} still up for grabs! [nervous] Is it as tense out there as it is in here?",
    "A3-4": "Lights must be bright out there! {leader_team} is way out front with {leader_marked}! {open_spots} still up for grabs. Pending North Pole review... [excited] and the workshop is ROARING!",
    "A3-5": "It's a sprint to the podium! {tied_teams} are tied at {tied_marked}! {open_spots} still up for grabs. Elf Code, rule nine: a tie is double the awesome... now somebody BREAK it!",
    "A3-6": "Big mover: {big_mover} just jumped {big_mover_gain} squares! That's not a comeback... [excited] that's a LAUNCH!",
}

ONES = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
        "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen",
        "nineteen", "twenty"]
TENS = {20: "twenty", 30: "thirty", 40: "forty"}


def words(n: int) -> str:
    n = int(n)
    if 0 <= n <= 20:
        return ONES[n]
    if n < 50:
        t, o = (n // 10) * 10, n % 10
        return TENS[t] + ("" if o == 0 else "-" + ONES[o])
    return str(n)


def squares(n: int) -> str:
    return f"{words(n)} square" + ("" if int(n) == 1 else "s")


def now() -> dt.datetime:
    return dt.datetime.now().astimezone()


# ---------------------------------------------------------------------------- benchmark log

def log_path(run: str, explicit: str | None) -> Path:
    return Path(explicit) if explicit else REPO / "docs" / "benchmarks" / f"{run}.log"


def state_path(run: str) -> Path:
    return WORK / run / "state.json"


def load_state(run: str) -> dict:
    p = state_path(run)
    return json.loads(p.read_text()) if p.exists() else {}


def save_state(run: str, st: dict) -> None:
    p = state_path(run)
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_text(json.dumps(st, indent=2, ensure_ascii=False))


def mark(run: str, step: str, note: str = "", logfile: str | None = None, at: dt.datetime | None = None) -> dt.datetime:
    t = at or now()
    st = load_state(run)
    marks = st.setdefault("marks", [])
    wake = next((dt.datetime.fromisoformat(m["t"]) for m in marks if m["step"] == "wake"), None)
    prev = dt.datetime.fromisoformat(marks[-1]["t"]) if marks else None
    since_wake = (t - wake).total_seconds() if wake else 0.0
    since_prev = (t - prev).total_seconds() if prev else 0.0
    marks.append({"step": step, "t": t.isoformat(timespec="milliseconds"), "note": note})
    save_state(run, st)
    lp = log_path(run, logfile)
    lp.parent.mkdir(parents=True, exist_ok=True)
    line = f"{t.isoformat(timespec='milliseconds')} | {run} | {step:<26} | +{since_wake:7.1f} s since wake | +{since_prev:6.1f} s step | {note}"
    with lp.open("a", encoding="utf-8") as f:
        f.write(line + "\n")
    print("BENCH " + line)
    return t


def totals(run: str, logfile: str | None = None, write: bool = True) -> None:
    st = load_state(run)
    marks = st.get("marks", [])
    if not marks:
        print("no marks yet")
        return
    wake = next((dt.datetime.fromisoformat(m["t"]) for m in marks if m["step"] == "wake"), dt.datetime.fromisoformat(marks[0]["t"]))
    out = [f"--- benchmark totals: {run} (wake {wake.strftime('%Y-%m-%d %H:%M:%S %Z')}) ---"]
    prev = wake
    for m in marks:
        t = dt.datetime.fromisoformat(m["t"])
        out.append(f"  {m['step']:<26} {t.strftime('%H:%M:%S.%f')[:-3]}  +{(t - wake).total_seconds():7.1f} s   (step {(t - prev).total_seconds():6.1f} s)")
        prev = t
    for label, prefix in (("WAKE -> RAW SERVES THE CLIP", "visible on GitHub"), ("WAKE -> VISIBLE TO HELPER (supabase)", "visible to helper")):
        hit = [m for m in marks if m["step"].startswith(prefix)]
        if hit:
            t = dt.datetime.fromisoformat(hit[0]["t"])
            out.append(f"  {label}: {(t - wake).total_seconds():.1f} s ({(t - wake).total_seconds() / 60:.2f} min)")
    text = "\n".join(out)
    print(text)
    if write:
        with log_path(run, logfile).open("a", encoding="utf-8") as f:
            f.write(text + "\n")


# ---------------------------------------------------------------------------- leaderboard

def anon_key() -> str:
    k = os.environ.get("SUPABASE_ANON_KEY", "").strip()
    if k:
        return k
    if BOARD_CONFIG.exists():
        keys = re.findall(r"supabaseAnonKey:\s*'([^']+)'", BOARD_CONFIG.read_text())
        keys = [x for x in keys if len(x) > 40]
        if keys:
            return keys[-1]
    sys.exit("No anon key: set SUPABASE_ANON_KEY (public anon key only) or BOARD_CONFIG_JS.")


def read_board(event_name: str) -> list[dict]:
    key = anon_key()
    q = urllib.parse.urlencode({
        "event": f"eq.{event_name}", "test": "eq.false",
        "select": "card_id,event,event_key,team,goal,needed,marked,locked,lock_ms,updated_ms,test,received_at",
    })
    req = urllib.request.Request(f"{SUPABASE_URL.rstrip('/')}/rest/v1/board?{q}",
                                 headers={"apikey": key, "Authorization": f"Bearer {key}", "Accept": "application/json"})
    with urllib.request.urlopen(req, timeout=20) as r:
        rows = json.loads(r.read().decode())
    keep = []
    for r in rows:
        if r.get("test") is True:
            continue
        if str(r.get("card_id") or "").upper() in EXCLUDED_CARD_IDS or str(r.get("team") or "").strip().lower() in EXCLUDED_TEAMS:
            continue
        keep.append(r)
    return keep


def rank(rows: list[dict]) -> list[dict]:
    # Same order as the leaderboard page (rankTeams): locked first by lock time, then needed asc, marked desc.
    def k(r):
        locked = bool(r.get("locked"))
        lm = int(r.get("lock_ms") or 0)
        return (0 if locked else 1, (0 if lm > 0 else 1, lm) if locked else (0, 0),
                int(r.get("needed") or 0) if not locked else 0, -int(r.get("marked") or 0), -int(r.get("updated_ms") or 0), str(r.get("team") or ""))
    return sorted(rows, key=k)


def act_for_slot(slot: str) -> int:
    if slot in ("03", "05"):
        return 1
    if slot in ("07", "09"):
        return 2
    return 3



# ---------------------------------------------------------------------------- team-name quoting (Jeff t347u, Dec 15 2026)
# Standing rule: every team name sent to ElevenLabs is wrapped in double quotes (the quoted test won).
TEAM_KEYS = ("leader_team", "runner_up", "close_team", "big_mover", "first_team", "second_team", "third_team")
_QUOTE_CHARS = '"\u201c\u201d'


def quote_team(name: str) -> str:
    """Wrap a team name in straight double quotes unless it is already quoted."""
    n = str(name).strip()
    if len(n) >= 2 and n[0] in _QUOTE_CHARS and n[-1] in _QUOTE_CHARS:
        return n
    return f'"{n}"'


def quote_team_values(v: dict) -> dict:
    """Copy of the template values with every team name quoted. tied_teams ("A and B") quotes each name."""
    out = dict(v)
    for k in TEAM_KEYS:
        if k in out and out[k] is not None:
            out[k] = quote_team(out[k])
    if out.get("tied_teams"):
        t = str(out["tied_teams"]).strip()
        parts = t.split(" and ")
        if len(parts) == 2:   # "A and B": quote each name on its own
            out["tied_teams"] = f"{quote_team(parts[0])} and {quote_team(parts[1])}"
        else:
            out["tied_teams"] = quote_team(t)
    return out


BREAK_TAG_RE = re.compile(r"\s*<\s*break\b[^>]*>\s*", re.I)
PAUSE_TAG_RE = re.compile(r"\s*\[\s*pause\s*\]\s*", re.I)


def v4_live_text(text: str) -> str:
    """Jeff t365u/t366u: bingo-night live spots use eleven_v4, which ignores <break> tags, and live v4 text carries no
    pause markers at all (no <break>, no [pause]). Drop them; keep the punctuation the templates already have."""
    if not text:
        return text
    out = text
    for rx in (BREAK_TAG_RE, PAUSE_TAG_RE):
        def rep(m):
            before = out[:m.start()].rstrip()
            after = out[m.end():].lstrip()
            if not before or not after:
                return ""
            return " "
        out = rx.sub(rep, out)
    return re.sub(r"[ \t]{2,}", " ", out).strip()


# ---- Combined bingo live clips (Jeff pt376u, t377u, Dec 16 2026).
# 1st+2nd: the 2nd bingo is confirmed while the 1st-bingo clip still waits for its song break. Slot 'next',
#   named next-c12-<waiting 1st-bingo clip>--<stamp>.mp3. APPROVED by Jeff (t377u); plays WITHOUT the 1st-bingo tail.
# 2nd+3rd: the 3rd bingo is confirmed while the 2nd-bingo clip still waits. Slot 'next',
#   named next-c23-<waiting 2nd-bingo clip>--<stamp>.mp3. The helper plays it as the 3rd bingo (game over) + 3rd-bingo tail.
# 1st+2nd+3rd: all three land before the 1st plays. Slot 'next', named next-c123-<waiting clip>--<stamp>.mp3, where the
#   waiting clip is the 1st-bingo clip or a waiting combined 1st+2nd clip. Played as the 3rd bingo (game over) + 3rd tail.
# 2nd+3rd and 1st+2nd+3rd lines APPROVED by Jeff (t378u), without "Pending North Pole review." (the 3rd tail opens with it).
COMBINED_BINGO_DRAFT_APPROVED = True   # Jeff t377u, Dec 16 2026
COMBINED_BINGO_DRAFT = "[excited] We have a BINGO! Make that TWO bingos! First place goes to... {first_team}! And second place goes to... {second_team}! Pending North Pole review... Jingle UP!"
COMBINED_23_DRAFT_APPROVED = True   # Jeff t378u, Dec 16 2026
COMBINED_23_DRAFT = "[excited] Bingo number TWO... and make that THREE! Second place goes to... {second_team}! And third place goes to... {third_team}!"
COMBINED_123_DRAFT_APPROVED = True   # Jeff t378u, Dec 16 2026
COMBINED_123_DRAFT = "[excited] We have a BINGO! Make that THREE bingos! First place goes to... {first_team}! Second place goes to... {second_team}! And third place goes to... {third_team}!"
COMBINED_VARIANTS = {"12": ("c12", COMBINED_BINGO_DRAFT_APPROVED), "23": ("c23", COMBINED_23_DRAFT_APPROVED),
                     "123": ("c123", COMBINED_123_DRAFT_APPROVED)}
NEXT_CLIP_NAME = r"next-\d{8}T\d{6}Z(?:-\d+)?"
C12_CLIP_NAME = r"next-c12-" + NEXT_CLIP_NAME + r"--\d{8}T\d{6}Z(?:-\d+)?"
COMBINED_CLIP_RE = re.compile(r"^next-c12-(" + NEXT_CLIP_NAME + r")--\d{8}T\d{6}Z(?:-\d+)?\.mp3$")
# any combined clip: group 1 = variant (12/23/123), group 2 = the waiting clip it replaces (without .mp3)
COMBINED_ANY_RE = re.compile(r"^next-c(123|23|12)-(" + NEXT_CLIP_NAME + "|" + C12_CLIP_NAME + r")--\d{8}T\d{6}Z(?:-\d+)?\.mp3$")


def combined_info(name: str):
    """(variant, superseded clip name) for a combined clip name, else None."""
    m = COMBINED_ANY_RE.match(name or "")
    return (m.group(1), m.group(2) + ".mp3") if m else None


def combined_bingo_text(first_team: str, second_team: str, third_team: str = "", variant: str = "12") -> str:
    tpl = {"12": COMBINED_BINGO_DRAFT, "23": COMBINED_23_DRAFT, "123": COMBINED_123_DRAFT}[variant]
    return v4_live_text(tpl.replace("{first_team}", quote_team(first_team)).replace("{second_team}", quote_team(second_team))
                        .replace("{third_team}", quote_team(third_team)))


def bingo_text(which: str, team: str) -> str:
    """Bingo live text (1st/2nd/3rd) from tools/bingo_templates.json with the team name quoted (Jeff t347u)."""
    tpl = json.loads((REPO / "tools" / "bingo_templates.json").read_text(encoding="utf-8"))
    b = tpl["bingo"][which]
    key = b["live_placeholder"].strip("{}")
    return v4_live_text(b["live_text"].replace("{" + key + "}", quote_team(team)))


def quote_names_in_text(text: str, names) -> str:
    """Custom middle (prepare --text): wrap each board team name in double quotes, unless already quoted."""
    for n in sorted({str(x).strip() for x in names if x and str(x).strip()}, key=len, reverse=True):
        pat = re.compile(r'(?<![\w"])' + re.escape(n) + r'(?![\w"])')
        text = pat.sub(lambda m: quote_team(m.group(0)), text)
    return text

def pick_middle(rows: list[dict], slot: str, prev: dict | None) -> tuple[str, str, dict]:
    ranked = rank(rows)
    locked = [r for r in ranked if r.get("locked")]
    open_n = 3 - len(locked)
    if open_n <= 0:
        sys.exit("Podium is full (three locked cards): this is the game-over flow, not a live board.")
    open_spots = {3: "All three spots", 2: "Second and third", 1: "Third place"}[open_n]
    live = [r for r in ranked if not r.get("locked")]
    if not live:
        sys.exit("No unlocked teams to talk about.")
    a = act_for_slot(slot)
    L = live[0]
    R = live[1] if len(live) > 1 else None
    ln, lm = int(L.get("needed") or 0), int(L.get("marked") or 0)
    v = {"open_spots": open_spots, "leader_team": L["team"], "leader_marked": squares(lm),
         "close_team": L["team"], "needed_to_win": squares(ln)}
    gap = None
    if R is not None:
        gap = int(R.get("needed") or 0) - ln
        v.update(runner_up=R["team"], gap=squares(abs(gap)) if gap else "zero squares")
    tie = R is not None and gap == 0 and int(R.get("marked") or 0) == lm
    if tie:
        v.update(tied_teams=f"{L['team']} and {R['team']}", tied_marked=squares(lm))
    if a == 1:
        if ln <= 2:
            tid = "A1-6"
        elif tie:
            tid = "A1-5"
        elif R is not None and gap >= 3:
            tid = "A1-4"
        elif R is not None and gap == 1:
            tid = "A1-2"
        else:
            tid = "A1-1"
    elif a == 2:
        if ln <= 2:
            tid = "A2-2"
        elif R is not None and gap >= 3:
            tid = "A2-3"
        else:
            tid = "A2-1"
    else:
        if ln == 1:
            tid = "A3-3"
        elif ln <= 2:
            tid = "A3-2"
        elif tie:
            tid = "A3-5"
        elif R is not None and gap >= 3:
            tid = "A3-4"
        elif R is not None:
            tid = "A3-1"
        else:
            tid = "A3-4"
    v = quote_team_values(v)   # Jeff t347u: team names in double quotes
    text = T[tid].format(**v)
    # Optional big-mover add-on (needs the previous snapshot of this run/event).
    if prev:
        before = {r["card_id"]: int(r.get("marked") or 0) for r in prev.get("rows", [])}
        movers = sorted(((int(r.get("marked") or 0) - before.get(r["card_id"], 0), r["team"]) for r in live if r["card_id"] in before), reverse=True)
        if movers and movers[0][0] >= 3:
            add_id = "A1-7" if a < 3 else "A3-6"
            add = T[add_id].format(big_mover=quote_team(movers[0][1]), big_mover_gain=words(movers[0][0]))
            if len(text) + 1 + len(add) <= MAX_LIVE_CHARS - 12:
                text = f"{text} {add}"
                tid += "+" + add_id
    return tid, text, {"ranked": ranked, "open_spots": open_spots}


# ---------------------------------------------------------------------------- opener freshness (Jeff, Dec 7 2026)
# No two consecutive live updates in an event may start with the same opener. Selection is driven by the board
# state, so the same template can repeat (runaway leader twice, close-to-bingo twice). Each Act 1 template has a
# small pool of alternate first sentences built ONLY from openers Jeff already wrote; the rest of the line and its
# freshness hedge ("on the latest board", "last I peeked", "as of my last peek", "last I checked",
# "Pending North Pole review") stay as approved.
OPENERS = ["Bingo update!", "Checking the board...", "Let's check our leaderboard!",
           "It's a sprint to the podium", "Lights must be bright out there!", "CODE RED!"]
# The legacy "Last I checked," start (A2/A3, older clips) counts as an opener for the comparison.
LEGACY_OPENERS = ["Last I checked,"]
OPENER_VARIANTS = {
    # Jeff t213u: one opener per update. An alternate REPLACES the approved line's opener; the rest of the line and
    # its freshness hedge stay as approved.
    # A1-1 first / early update
    "A1-1": [
        "Bingo update! On the latest board, {leader_team} leads with {leader_marked}.",
        "Checking the board... As of my last peek, {leader_team} leads with {leader_marked}.",
        "Let's check our leaderboard! On the latest board, {leader_team} leads with {leader_marked}.",
        "Lights must be bright out there! On the latest board, {leader_team} leads with {leader_marked}.",
    ],
    # A1-2 tight race
    "A1-2": [
        "Lights must be bright out there! {leader_team} is posting some big numbers, but {runner_up} isn't taking it sitting down.",
        "Bingo update! {leader_team} is posting some big numbers, but {runner_up} isn't taking it sitting down.",
        "Checking the board... {leader_team} is posting some big numbers, but {runner_up} isn't taking it sitting down.",
        "Let's check our leaderboard! {leader_team} is posting some big numbers, but {runner_up} isn't taking it sitting down.",
    ],
    # A1-3 tight race (b): not auto-selected yet; kept for manual use
    "A1-3": [
        "Checking the board... as of my last peek, {leader_team} and {runner_up} are {gap} apart.",
        "Bingo update! As of my last peek, {leader_team} and {runner_up} are {gap} apart.",
        "Let's check our leaderboard! As of my last peek, {leader_team} and {runner_up} are {gap} apart.",
        "Lights must be bright out there! As of my last peek, {leader_team} and {runner_up} are {gap} apart.",
    ],
    # A1-4 runaway leader
    "A1-4": [
        "It's a sprint to the podium, with {leader_team} way out front at {leader_marked}.",
        "Bingo update! {leader_team} is way out front at {leader_marked}.",
        "Checking the board... {leader_team} is way out front at {leader_marked}.",
        "Let's check our leaderboard! {leader_team} is way out front at {leader_marked}.",
        "Lights must be bright out there! {leader_team} is way out front at {leader_marked}.",
    ],
    # A1-5 tie: "Last I checked," inside the line is the approved freshness hedge, not the opener
    "A1-5": [
        "Let's check our leaderboard! Last I checked, {tied_teams} are tied at {tied_marked}.",
        "Bingo update! Last I checked, {tied_teams} are tied at {tied_marked}.",
        "Checking the board... Last I checked, {tied_teams} are tied at {tied_marked}.",
        "Lights must be bright out there! Last I checked, {tied_teams} are tied at {tied_marked}.",
    ],
    # A1-6 close to bingo
    "A1-6": [
        "Bingo update! {close_team} is {needed_to_win} from bingo on the latest board!",
        "Checking the board... {close_team} is {needed_to_win} from bingo on the latest board!",
        "Let's check our leaderboard! {close_team} is {needed_to_win} from bingo on the latest board!",
        "It's a sprint to the podium... {close_team} is {needed_to_win} from bingo on the latest board!",
        "Lights must be bright out there! {close_team} is {needed_to_win} from bingo on the latest board!",
    ],
}
# Jeff t349u: the approved A2 lines now carry their own openers. Alternates only swap that opener for another opener
# Jeff already wrote (same rule as Act 1, Jeff t213u); "Last I checked," inside the line is the freshness hedge.
OPENER_VARIANTS.update({
    "A2-1": [
        "Bingo update! Last I checked, {leader_team} has {leader_marked}.",
        "Checking the board... Last I checked, {leader_team} has {leader_marked}.",
        "Let's check our leaderboard! Last I checked, {leader_team} has {leader_marked}.",
        "Lights must be bright out there! Last I checked, {leader_team} has {leader_marked}.",
    ],
    "A2-2": [
        "Lights must be bright out there! Last I checked, {close_team} is {needed_to_win} from bingo!",
        "Bingo update! Last I checked, {close_team} is {needed_to_win} from bingo!",
        "Checking the board... Last I checked, {close_team} is {needed_to_win} from bingo!",
        "Let's check our leaderboard! Last I checked, {close_team} is {needed_to_win} from bingo!",
    ],
    "A2-3": [
        "It's a sprint to the podium! Last I checked, {leader_team} is way out front with {leader_marked}.",
        "Bingo update! Last I checked, {leader_team} is way out front with {leader_marked}.",
        "Checking the board... Last I checked, {leader_team} is way out front with {leader_marked}.",
        "Let's check our leaderboard! Last I checked, {leader_team} is way out front with {leader_marked}.",
        "Lights must be bright out there! Last I checked, {leader_team} is way out front with {leader_marked}.",
    ],
})
# Jeff t359u-t364u: the approved A3 lines carry their own openers ("Last I checked" dropped); "CODE RED!" (A3-3) is that
# line's opener. Alternates only swap the opener for another of Jeff's openers; the rest of the line stays as approved.
OPENER_VARIANTS.update({
    "A3-1": [
        "Checking the board... {leader_team} has {leader_marked}, and {runner_up} is {gap} back!",
        "Bingo update! {leader_team} has {leader_marked}, and {runner_up} is {gap} back!",
        "Let's check our leaderboard! {leader_team} has {leader_marked}, and {runner_up} is {gap} back!",
        "Lights must be bright out there! {leader_team} has {leader_marked}, and {runner_up} is {gap} back!",
        "CODE RED! {leader_team} has {leader_marked}, and {runner_up} is {gap} back!",
    ],
    "A3-2": [
        "Let's check our leaderboard! {close_team} is {needed_to_win} from bingo!",
        "Bingo update! {close_team} is {needed_to_win} from bingo!",
        "Checking the board... {close_team} is {needed_to_win} from bingo!",
        "Lights must be bright out there! {close_team} is {needed_to_win} from bingo!",
        "CODE RED! {close_team} is {needed_to_win} from bingo!",
    ],
    "A3-3": [
        "CODE RED! {close_team} needs just {needed_to_win}!",
        "Bingo update! {close_team} needs just {needed_to_win}!",
        "Checking the board... {close_team} needs just {needed_to_win}!",
        "Let's check our leaderboard! {close_team} needs just {needed_to_win}!",
        "It's a sprint to the podium! {close_team} needs just {needed_to_win}!",
        "Lights must be bright out there! {close_team} needs just {needed_to_win}!",
    ],
    "A3-4": [
        "Lights must be bright out there! {leader_team} is way out front with {leader_marked}!",
        "Bingo update! {leader_team} is way out front with {leader_marked}!",
        "Checking the board... {leader_team} is way out front with {leader_marked}!",
        "Let's check our leaderboard! {leader_team} is way out front with {leader_marked}!",
        "It's a sprint to the podium! {leader_team} is way out front with {leader_marked}!",
        "CODE RED! {leader_team} is way out front with {leader_marked}!",
    ],
    "A3-5": [
        "It's a sprint to the podium! {tied_teams} are tied at {tied_marked}!",
        "Bingo update! {tied_teams} are tied at {tied_marked}!",
        "Checking the board... {tied_teams} are tied at {tied_marked}!",
        "Let's check our leaderboard! {tied_teams} are tied at {tied_marked}!",
        "Lights must be bright out there! {tied_teams} are tied at {tied_marked}!",
        "CODE RED! {tied_teams} are tied at {tied_marked}!",
    ],
})
HEDGES = ["on the latest board", "last i peeked", "as of my last peek", "last i checked", "pending north pole review"]
MAX_CAPPED_WORDS = 3


SENT_SPLIT_RE = re.compile(r"(?:\.\.\.|[.!?])\s+")


def pool_openers_in(text: str) -> list[str]:
    """Pool openers (Jeff's openers) found at the start of the text or at the start of its second sentence.
    More than one means two openers are stacked (Jeff t213u: one opener per update)."""
    t = (text or "").strip()
    found = []
    first = opener_of(t)
    if first in OPENERS:
        found.append(first)
    parts = SENT_SPLIT_RE.split(t, maxsplit=1)
    if first and len(parts) > 1:
        second = opener_of(parts[1])
        if second in OPENERS:
            found.append(second)
    return found


def opener_of(text: str) -> str:
    """The known opener a live text starts with ('' if none)."""
    t = (text or "").strip()
    t = LEADING_TAG_RE.sub("", t).strip()   # Jeff t366u: a leading v4 vocal tag does not hide the opener
    for o in sorted(OPENERS + LEGACY_OPENERS, key=len, reverse=True):
        if t.lower().startswith(o.lower()):
            return o
    return ""


LEADING_TAG_RE = re.compile(r"^\s*\[[^\]\n]{1,40}\]\s*")
PH_RE = re.compile(r"\{(\w+)\}")


def head_prefix_regex(head_tmpl: str) -> re.Pattern:
    pat, pos = "^", 0
    for m in PH_RE.finditer(head_tmpl):
        pat += re.escape(head_tmpl[pos:m.start()]) + "(.+?)"
        pos = m.end()
    return re.compile(pat + re.escape(head_tmpl[pos:]), re.S)


def choose_opener_variant(tid: str, text: str, prev_text: str | None) -> tuple[str, str]:
    """Act 1, (Jeff t349u) Act 2 and (Jeff t359u) Act 3. If the previous live clip of the same event started with the same opener as `text`, replace the
    head of this line (its approved first sentence) with the first approved alternate head whose opener differs.
    Returns (text, note)."""
    base = tid.split("+")[0]
    variants = OPENER_VARIANTS.get(base)
    if not variants or not prev_text:
        return text, ""
    prev_op = opener_of(prev_text)
    cur_op = opener_of(text)
    if not prev_op or prev_op != cur_op:
        return text, ""
    full_tmpl = T[base]
    core = _strip_addon(text, tid)
    for head in variants:          # which head (primary or an earlier alternate) produced this text?
        m = head_prefix_regex(head).match(core)
        if m:
            break
    else:
        return text, f"WARNING: could not match the opening of {base}; opener not rotated"
    names = PH_RE.findall(head)
    vals: dict[str, str] = {}
    for n, v in zip(names, m.groups()):
        vals.setdefault(n, v)
    for alt in variants:
        alt_op = opener_of(alt)
        if alt_op == prev_op:
            continue
        try:
            new_head = alt.format(**vals)
        except KeyError:
            continue
        return new_head + text[m.end():], (
            f"opener rotated: {cur_op!r} -> {alt_op!r} (previous clip of this event started with {prev_op!r})")
    return text, f"WARNING: no alternate opener available for {base}; previous clip started with {prev_op!r}"


def _strip_addon(text: str, tid: str) -> str:
    """Drop a trailing big-mover add-on (A1-7 / A3-6) so the main template's values can be recovered."""
    parts = tid.split("+")
    if len(parts) < 2:
        return text
    i = text.find(" Big mover: ")
    return text[:i] if i > 0 else text


def previous_live_text(event_key: str) -> tuple[str | None, str]:
    """Text of the newest published live clip for this event_key, from the local manifest.json (publish writes the
    text there and commits it; dj_live_clips rows carry no text)."""
    p = REPO / "manifest.json"
    try:
        m = json.loads(p.read_text(encoding="utf-8"))
    except Exception as e:
        return None, f"manifest.json unreadable ({e})"
    rows = [e for e in m.get("live", []) if e.get("event_key") == event_key and e.get("text")]
    if not rows:
        return None, f"no published live clip with text for {event_key} in manifest.json"
    rows.sort(key=lambda e: str(e.get("created_at") or ""))
    last = rows[-1]
    return last["text"], f"previous clip {last.get('file')} ({last.get('created_at')})"


def freshness_checks(text: str, prev_text: str | None, leadin: str) -> list[str]:
    """Checks shared by template and custom live middles. Returns printable lines (WARNING/OK)."""
    out = []
    low = text.lower()
    hedge = [h for h in HEDGES if h in low]
    out.append(("OK: freshness hedge present (" + ", ".join(f"'{h}'" for h in hedge) + ")") if hedge
               else "WARNING: no freshness hedge (use 'on the latest board', 'last I peeked', 'as of my last peek', 'last I checked' or 'Pending North Pole review')")
    op, pop = opener_of(text), opener_of(prev_text or "")
    if prev_text and pop and op == pop:
        out.append(f"WARNING: starts with the same opener as the previous clip of this event ({op!r})")
    elif prev_text:
        out.append(f"OK: opener {op or '(none of the known openers)'!r} differs from the previous clip {pop or '(none of the known openers)'!r}")
    else:
        out.append("OK: no previous live clip of this event to compare the opener with")
    total = len(text)   # Jeff t213u: live piece only (middle + outro); the pre-recorded lead-in is not counted
    lead_note = f"; lead-in {len(leadin)} chars not counted" if leadin else ""
    out.append((f"OK: live piece {total} chars (<= {MAX_LIVE_CHARS}{lead_note})" if total <= MAX_LIVE_CHARS
                else f"WARNING: live piece {total} chars (> {MAX_LIVE_CHARS}{lead_note}; the outro is dropped when it does not fit)"))
    stacked = pool_openers_in(text)
    out.append("OK: one opener at the start" if len(stacked) <= 1
               else f"WARNING: {len(stacked)} openers stacked ({'; '.join(stacked)}); use one opener per update")
    body = text
    for o in set(OUTROS.values()):
        if o and body.endswith(o):
            body = body[: -len(o)]
    capped = [w for w in re.findall(r"[A-Za-z']+", body) if len(w) >= 2 and w.isupper()]
    out.append((f"OK: {len(capped)} capped word(s)" + (f" ({', '.join(capped)})" if capped else "")
                if len(capped) <= MAX_CAPPED_WORDS else f"WARNING: {len(capped)} capped words ({', '.join(capped)}); at most about {MAX_CAPPED_WORDS}"))
    return out


# ---------------------------------------------------------------------------- audio

def ffmpeg(*args: str, capture: bool = True) -> subprocess.CompletedProcess:
    r = subprocess.run(["ffmpeg", "-hide_banner", "-nostdin", *args], capture_output=capture, text=True)
    if r.returncode != 0:
        sys.exit(f"ffmpeg failed: {' '.join(args)}\n{r.stderr[-1500:]}")
    return r


def loudness(path: Path) -> tuple[float, float]:
    r = ffmpeg("-i", str(path), "-af", "ebur128=peak=true", "-f", "null", "-")
    i = re.findall(r"I:\s+(-?[\d.]+) LUFS", r.stderr)
    tp = re.findall(r"Peak:\s+(-?[\d.]+) dBFS", r.stderr)
    return (float(i[-1]) if i else float("nan"), float(tp[-1]) if tp else float("nan"))


def duration(path: Path) -> float:
    out = subprocess.run(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", str(path)],
                         capture_output=True, text=True).stdout.strip()
    return float(out or 0)


def level(src: Path, dest: Path, lufs: float = -16.0, tp: float = -1.8, lra: float = 11.0) -> dict:
    chain = "highpass=f=70,aresample=44100"
    p1 = ffmpeg("-i", str(src), "-af", f"{chain},loudnorm=I={lufs}:TP={tp}:LRA={lra}:print_format=json", "-f", "null", "-")
    m = re.search(r"\{[^{}]*\"input_i\"[^{}]*\}", p1.stderr, re.S)
    if not m:
        sys.exit("could not parse loudnorm pass 1")
    s = json.loads(m.group(0))
    ffmpeg("-y", "-i", str(src), "-af",
           f"{chain},loudnorm=I={lufs}:TP={tp}:LRA={lra}:measured_I={s['input_i']}:measured_TP={s['input_tp']}:"
           f"measured_LRA={s['input_lra']}:measured_thresh={s['input_thresh']}:offset={s['target_offset']}:linear=true",
           "-ar", "44100", "-ac", "1", "-c:a", "libmp3lame", "-b:a", "192k", str(dest))
    i, peak = loudness(dest)
    return {"lufs": i, "true_peak": peak, "duration": round(duration(dest), 3), "input_lufs": float(s["input_i"])}


# ---------------------------------------------------------------------------- github

def gh_json(path: str) -> dict | list | None:
    r = subprocess.run(["gh", "api", "-H", "Accept: application/vnd.github+json", path], capture_output=True, text=True)
    if r.returncode != 0:
        return None
    try:
        return json.loads(r.stdout)
    except json.JSONDecodeError:
        return None


def gh_raw(path: str) -> str | None:
    r = subprocess.run(["gh", "api", "-H", "Accept: application/vnd.github.raw", path], capture_output=True, text=True)
    return r.stdout if r.returncode == 0 else None


def raw_ok(rel: str, sha: str | None = None) -> bool:
    url = f"https://raw.githubusercontent.com/{GITHUB_REPO}/{BRANCH}/{rel}?t={int(time.time())}"
    try:
        with urllib.request.urlopen(urllib.request.Request(url, headers={"Cache-Control": "no-cache"}), timeout=15) as r:
            body = r.read()
        if sha is None:
            return True
        import hashlib
        return hashlib.sha256(body).hexdigest() == sha
    except Exception:
        return False


# ---------------------------------------------------------------------------- commands

def mcp_call(text: str) -> dict:
    return {
        "namespace": "user-Elevenlabs",
        "toolName": "creative_generate_speech",
        "arguments": {"prompt": text, "model_id": MODEL_ID, "voice_id": VOICE_ID, "generations_count": 1},
    }


def cmd_prepare(a) -> int:
    st = load_state(a.run)
    if st.get("marks") and not a.fresh:
        print(f"NOTE: run {a.run} already has marks; appending (use --fresh to restart the clock).")
    if a.fresh and state_path(a.run).exists():
        state_path(a.run).unlink()
    wake_at = dt.datetime.fromisoformat(a.wake_at) if a.wake_at else None
    if wake_at and wake_at.tzinfo is None:
        wake_at = wake_at.astimezone()
    mark(a.run, "wake", a.wake_note or "agent woke for the live board", a.log, at=wake_at)
    try:
        rows = read_board(a.event_name)
    except Exception as e:  # never stall the night on the board read
        mark(a.run, "board read FAILED", str(e), a.log)
        print("Board read failed. Fallback: skip TTS; the helper plays the lead-in + stand-in.", file=sys.stderr)
        return 3
    mark(a.run, "board read", f"{len(rows)} card(s) test=false: " + "; ".join(
        f"{r['team']} {r['card_id']} needed {r.get('needed')} marked {r.get('marked')}{' LOCKED' if r.get('locked') else ''}" for r in rank(rows)), a.log)
    if not rows:
        print("No real cards on the board. Do not publish; the helper plays the lead-in + stand-in.", file=sys.stderr)
        return 4
    prev_path = WORK / f"board-{a.event_name.replace(' ', '_')}.json"
    prev = json.loads(prev_path.read_text()) if prev_path.exists() else None
    tid, middle, info = pick_middle(rows, a.slot, prev)
    prev_text, prev_src = previous_live_text(a.event_key)
    rot_note = ""
    custom = (getattr(a, "text", None) or "").strip()
    if custom:
        # Jeff t210u: a riffed live middle instead of a template. Templates stay the default and the fallback.
        middle = quote_names_in_text(custom, [r["team"] for r in rows])   # Jeff t347u
        if middle != custom:
            print(f"Team names quoted for TTS (Jeff t347u): {middle}")
        tid = f"custom (template would be {tid})"
    else:
        middle, rot_note = choose_opener_variant(tid, middle, prev_text)
    outro = a.outro if a.outro is not None else OUTROS.get(a.slot, "Jingle UP!")
    if custom and outro and middle.endswith(outro):
        outro = ""   # the riff already ends with the outro
    text = f"{middle} {outro}".strip() if outro else middle
    v4 = v4_live_text(text)   # Jeff t365u: eleven_v4 ignores <break> tags; emit ellipses instead
    if v4 != text:
        print(f"<break> tags converted to ellipses for eleven_v4 (Jeff t365u): {v4}")
        text = v4
    lead = LEADINS.get(a.slot, "")
    dropped = ""
    # Jeff t213u: the character budget counts only the live piece (middle + outro); the pre-recorded lead-in
    # is not counted. If the live piece alone is over MAX_LIVE_CHARS, drop the outro (existing fallback).
    if outro and len(text) > MAX_LIVE_CHARS:
        text, dropped = middle, outro
    prev_path.parent.mkdir(parents=True, exist_ok=True)
    prev_path.write_text(json.dumps({"t": now().isoformat(), "rows": rows}, indent=2))
    st = load_state(a.run)
    st.update(slot=a.slot, event_key=a.event_key, template=tid, text=text, billed=len(text), leadin=lead)
    save_state(a.run, st)
    mark(a.run, "text ready", f"{tid}, {len(text)} billed chars{' (outro dropped: ' + dropped + ')' if dropped else ''}"
         + (f"; {rot_note}" if rot_note else ""), a.log)
    print()
    print(f"Template: {tid}   open spots: {info['open_spots']}")
    print(f"Previous live clip of {a.event_key}: {prev_src}" + (f" | opener {opener_of(prev_text)!r}" if prev_text else ""))
    if rot_note:
        print(rot_note)
    for line in freshness_checks(text, prev_text, lead):
        print("  " + line)
    print(f"Lead-in (pre-recorded, slot {a.slot}): {lead!r} ({len(lead)} chars)")
    print(f"LIVE TEXT ({len(text)} billed characters; lead-in + live = {len(lead) + 1 + len(text) if lead else len(text)}):")
    print(text)
    if len(text) < 150:
        print(f"(note: under the 150-{MAX_LIVE_CHARS} target for the live piece; fine for the board as it stands)")
    print()
    out = WORK / a.run / f"{a.slot}-tts.mp3"
    print("NEXT -- DO IT NOW, NOTHING BETWEEN prepare AND THE TTS CALL (no exploring, no docs, no re-reading; dry run 2 lost 66 s here):")
    print("Make exactly ONE ElevenLabs MCP call (CallDynamicTool), then mark 'TTS requested':")
    print(json.dumps(mcp_call(text), indent=2, ensure_ascii=False))
    print(f"Then poll creative_get_flow_run_status(flow_id, session_ids) until all_completed; take the media master_url")
    print(f"(or creative_get_generations full_res_url) and run:\n  python3 tools/live_update.py publish --run {a.run} --slot {a.slot} --event-key {a.event_key} --url '<url>'")
    print(f"(download target: {out})")
    return 0


def cmd_mark(a) -> int:
    mark(a.run, a.step, a.note or "", a.log)
    return 0


def auto_route_publish(a) -> None:
    """Jeff t402u/t403u: route a 3rd-bingo clip published as slot 'next' to slot 15 (reads Supabase with the anon key only)."""
    if a.slot != "next" or getattr(a, "combined_supersedes", None):
        return
    if getattr(a, "no_auto_route", False):
        print("NOTE: --no-auto-route: slot 'next' kept without the 3rd-bingo check (the helper's own bingo count still makes a 3rd bingo game over).")
        return
    try:
        clips = dj_supabase.live_clips(a.event_key, limit=60)
        events = dj_supabase.helper_events(a.event_key, kinds=["go_live", "clip_seen", "clip_played", "spot_start", "spot_end"], limit=5000)
    except Exception as e:  # noqa: BLE001
        print(f"WARNING: could not check the bingo count ({e}); slot 'next' kept. The helper's own bingo count still makes a 3rd bingo game over.",
              file=sys.stderr)
        return
    locked = None
    if getattr(a, "event_name", None):
        try:
            locked = len([r for r in read_board(a.event_name) if r.get("locked")])
        except Exception as e:  # noqa: BLE001
            print(f"WARNING: could not read the leaderboard for '{a.event_name}' ({e}); routing by the clip count only.", file=sys.stderr)
    slot, notes, ok = route_bingo_slot(a.event_key, a.slot, getattr(a, "combined_supersedes", None), clips, events, locked)
    for ln in notes:
        print(ln)
    if not ok:
        sys.exit(7)
    a.slot = slot


DOWNLOAD_UA = "curl/8.14.1"


def copy_unless_same(src, dst) -> None:
    """shutil.copyfile, but a no-op when src and dst are the same file (e.g. --mp3 already points at the work copy)."""
    src, dst = Path(src), Path(dst)
    try:
        if dst.exists() and os.path.samefile(src, dst):
            return
    except OSError:
        pass
    if os.path.abspath(src) == os.path.abspath(dst):
        return
    shutil.copyfile(src, dst)


def _looks_like_audio(path: Path) -> bool:
    try:
        head = path.read_bytes()[:16]
    except OSError:
        return False
    if len(head) < 1024 and path.stat().st_size < 1024:
        return False
    return head.startswith(b"ID3") or (len(head) > 1 and head[0] == 0xFF and (head[1] & 0xE0) == 0xE0) or head[4:8] == b"ftyp"


def _download_curl(url: str, dst: Path) -> str:
    """'' on success, else an error string."""
    if not shutil.which("curl"):
        return "curl not installed"
    tmp = dst.with_suffix(dst.suffix + ".part")
    r = subprocess.run(["curl", "-fsSL", "--max-time", "90", "-o", str(tmp), url], capture_output=True, text=True)
    if r.returncode != 0:
        tmp.unlink(missing_ok=True)
        return f"curl exit {r.returncode}: {(r.stderr or '').strip()[:200]}"
    if not tmp.exists() or not _looks_like_audio(tmp):
        tmp.unlink(missing_ok=True)
        return "curl: downloaded file is not audio"
    os.replace(tmp, dst)
    return ""


def _download_urllib(url: str, dst: Path) -> str:
    tmp = dst.with_suffix(dst.suffix + ".part")
    try:
        req = urllib.request.Request(url, headers={"User-Agent": DOWNLOAD_UA, "Accept": "*/*"})
        with urllib.request.urlopen(req, timeout=60) as r, tmp.open("wb") as f:
            shutil.copyfileobj(r, f)
    except Exception as e:  # HTTPError, URLError, timeouts
        tmp.unlink(missing_ok=True)
        return f"urllib: {e}"
    if not _looks_like_audio(tmp):
        tmp.unlink(missing_ok=True)
        return "urllib: downloaded file is not audio"
    os.replace(tmp, dst)
    return ""


def download_audio(url: str, dst, fallback_url: str | None = None) -> str:
    """Download TTS audio to dst. ElevenLabs download URLs answered urllib with HTTP 403 (rehearsal 2) while
    curl -fsSL worked, so curl is tried first, then urllib with a curl User-Agent; then the same for
    --fallback-url (ElevenLabs fallback_download_url). Exits with a clear message if every attempt fails."""
    dst = Path(dst)
    urls = [("--url", url)] + ([("--fallback-url", fallback_url)] if fallback_url and fallback_url != url else [])
    errors = []
    for label, u in urls:
        for how, fn in (("curl -fsSL", _download_curl), ("urllib", _download_urllib)):
            err = fn(u, dst)
            if not err:
                if errors:
                    print(f"download: {label} via {how} OK (after: {'; '.join(errors)})")
                return f"{label} via {how}"
            errors.append(f"{label} via {how}: {err}")
    for e in errors:
        print("download failed: " + e, file=sys.stderr)
    sys.exit("could not download the TTS audio from --url" + (" or --fallback-url" if fallback_url else
             " (tip: pass --fallback-url '<fallback_download_url>')") + "; or download it yourself and pass --mp3")


def cmd_publish(a) -> int:
    import hashlib
    from_file = getattr(a, "from_file", None)
    dry = bool(getattr(a, "dry_run", False))
    if from_file and (a.url or a.mp3):
        sys.exit("--from-file cannot be combined with --url/--mp3")
    if not from_file and not a.url and not a.mp3:
        sys.exit("give --url, --mp3 or --from-file")
    auto_route_publish(a)   # Jeff t402u/t403u: a 3rd bingo published as slot 'next' goes to slot 15 (or is refused)
    st = load_state(a.run)
    steps = [m["step"] for m in st.get("marks", [])]
    if from_file and not dry:
        mark(a.run, "existing clip selected", f"{from_file} (no TTS, published byte-for-byte)", a.log)
    elif not from_file and "TTS returned" not in steps:
        mark(a.run, "TTS returned", a.tts_note or "TTS ready (marked by publish)", a.log)
    text = a.text or st.get("text", "")
    workdir = WORK / a.run
    workdir.mkdir(parents=True, exist_ok=True)
    raw = workdir / f"{a.slot}-tts.mp3"
    if from_file:
        src = Path(from_file)
        if not src.is_file() or src.stat().st_size < 1024:
            sys.exit(f"--from-file: missing or too small: {src}")
        leveled = workdir / f"{a.slot}-from-file.mp3"
        copy_unless_same(src, leveled)   # already a finished, leveled live clip: no re-encode
        sha_src = hashlib.sha256(src.read_bytes()).hexdigest()
        li, lt = loudness(leveled)
        res = {"lufs": li, "true_peak": lt, "duration": round(duration(leveled), 3), "input_lufs": li}
        print(f"from-file: {src} ({src.stat().st_size} bytes, sha256 {sha_src}); copied unchanged, no leveling")
    else:
        if a.url:
            used = download_audio(a.url, raw, getattr(a, "fallback_url", None))
            mark(a.run, "TTS downloaded", f"{raw.stat().st_size} bytes ({used})", a.log)
        elif a.mp3:
            copy_unless_same(a.mp3, raw)
        else:
            sys.exit("give --url, --mp3 or --from-file")
        leveled = workdir / f"{a.slot}-live-leveled.mp3"
        res = level(raw, leveled)
    lead = LEADIN_FILES.get(a.slot)
    match = ""
    if lead and lead.exists():
        li, lt = loudness(lead)
        match = f"; lead-in {li:.1f} LUFS / TP {lt:.1f} (delta {res['lufs'] - li:+.1f} LU)"
    if res["true_peak"] > -1.4:
        print(f"WARNING: true peak {res['true_peak']:.1f} dBTP is hotter than -1.5", file=sys.stderr)
    if not dry:
        mark(a.run, "mixed" if not from_file else "existing clip ready", f"{res['duration']:.2f}s, {res['lufs']:.1f} LUFS, TP {res['true_peak']:.1f} dBTP, mono 44.1k 192k (input {res['input_lufs']:.1f}){match}", a.log)
    if dry:
        sha = hashlib.sha256(leveled.read_bytes()).hexdigest()
        stamp = dt.datetime.now(dt.timezone.utc).strftime("%Y%m%dT%H%M%SZ")
        print("DRY RUN: nothing committed, pushed or inserted.")
        print(f"  source for publish: {leveled} ({leveled.stat().st_size} bytes)")
        print(f"  sha256: {sha}")
        print(f"  would publish as: live/{a.event_key}/{a.slot}-{stamp}.mp3 (stamp = publish time, UTC)")
        print(f"  would insert dj_live_clips row: event_key={a.event_key} slot={a.slot} sha256={sha} size={leveled.stat().st_size} duration={res['duration']}")
        return 0
    if a.no_publish:
        print(f"--no-publish: leveled file at {leveled}")
        totals(a.run, a.log)
        return 0
    cmd = [sys.executable, "-u", str(REPO / "tools" / "publish_live_clip.py"), str(leveled), "--slot", a.slot, "--event-key", a.event_key,
           "--raw-timeout", str(a.verify_seconds)]
    if text:
        cmd += ["--text", text]
    if getattr(a, "combined_supersedes", None):
        if a.slot != "next":
            sys.exit("--combined-supersedes is only for --slot next")
        cmd += ["--combined-supersedes", a.combined_supersedes]
        if getattr(a, "combined_variant", None) and a.combined_variant != "12":
            cmd += ["--combined-variant", a.combined_variant]
    proc = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, cwd=str(REPO))
    out_lines: list[str] = []
    rel = sha = commit = ""
    row_id = None
    for line in proc.stdout:  # mark each step the moment it happens
        out_lines.append(line)
        print(line, end="")
        joined = "".join(out_lines)
        if line.startswith("PUSHED "):
            m = re.search(r'"file":\s*"([^"]+)"', joined)
            rel = m.group(1) if m else ""
            shm = re.search(r'"sha256":\s*"([0-9a-f]{64})"', joined)
            sha = shm.group(1) if shm else ""
            cm = re.search(r"Committed (\w+)", joined)
            commit = cm.group(1) if cm else "?"
            mark(a.run, "push done", f"{rel} commit {commit}", a.log)
        elif line.startswith("RAW OK "):
            mark(a.run, "visible on GitHub (raw)", f"raw.githubusercontent.com serves {rel} (sha256 ok)", a.log)
        elif line.startswith("SUPABASE ROW "):
            row_id = line.split()[2]
            mark(a.run, "supabase row", f"dj_live_clips id {row_id} ({a.event_key} slot {a.slot})", a.log)
    err = proc.stderr.read()
    rc = proc.wait()
    if err:
        print(err, file=sys.stderr)
    if rc != 0:
        mark(a.run, {2: "push FAILED", 3: "raw check FAILED", 4: "supabase insert FAILED"}.get(rc, "publish FAILED"), err.strip()[-300:], a.log)
        totals(a.run, a.log)
        return 2
    # Visible to the helper: the same anon SELECT the helper runs.
    seen = False
    for _ in range(10):
        try:
            rows = dj_supabase.live_clips(a.event_key, limit=10)
            hit = next((r for r in rows if str(r.get("id")) == str(row_id)), None)
            if hit and hit.get("slot") == a.slot:
                mark(a.run, "visible to helper (supabase)", f"anon select returns id {row_id}, newest for slot {a.slot}: {rows[0].get('id') == hit.get('id')}", a.log)
                seen = True
                break
        except Exception as e:
            print(f"supabase check: {e}", file=sys.stderr)
        time.sleep(1)
    if not seen:
        mark(a.run, "NOT visible via supabase", f"row {row_id}", a.log)
    totals(a.run, a.log)
    print("The helper (SyncIntervalSeconds 20) should log 'LIVE CLIP FIRST SEEN ... via supabase' within ~20 s of 'visible to helper (supabase)'.")
    return 0


# ---------------------------------------------------------------------------- telemetry + timing

def norm(s: str) -> str:
    return re.sub(r"[^a-z0-9]", "", (s or "").lower())


def loose(a_: str, b_: str) -> bool:
    if not (a_ and b_):
        return False
    if a_ == b_:
        return True
    return min(len(a_), len(b_)) >= 4 and (a_ in b_ or b_ in a_)


def parse_when(s: str, base: dt.datetime | None = None) -> dt.datetime:
    """HH:MM[:SS] today (local), or ISO 8601."""
    s = s.strip()
    if re.match(r"^\d{1,2}:\d{2}(:\d{2}(\.\d+)?)?$", s):
        parts = s.split(":")
        h, m = int(parts[0]), int(parts[1])
        sec = float(parts[2]) if len(parts) > 2 else 0.0
        b = (base or now())
        return b.replace(hour=h, minute=m, second=int(sec), microsecond=int((sec % 1) * 1e6))
    t = dt.datetime.fromisoformat(s.replace("Z", "+00:00"))
    return t.astimezone()  # always report in the box's local zone (America/Denver)


def parse_offset(s: str) -> float:
    """'13:30' -> 810 s; '90' -> 90 s; '-0:30' allowed."""
    neg = s.startswith("-")
    s = s.lstrip("+-")
    parts = [float(x) for x in s.split(":")]
    v = 0.0
    for x in parts:
        v = v * 60 + x
    return -v if neg else v


def track_table() -> list[dict]:
    p = REPO / "helper" / "track-durations.json"
    return json.loads(p.read_text(encoding="utf-8")).get("tracks", []) if p.exists() else []


def table_entry(title: str, artist: str) -> dict | None:
    nt, na = norm(title), norm(artist)
    best, score = None, -1
    for t in track_table():
        titles = [norm(t.get("title", "")), norm(t.get("catalog_title", ""))]
        artists = [norm(t.get("artist", "")), norm(t.get("catalog_artist", ""))]
        ts = max([(1000 + len(x)) if x == nt else (len(x) if loose(x, nt) else -1) for x in titles if x] or [-1])
        if ts < 0 or not any(loose(y, na) for y in artists if y):
            continue
        if ts > score:
            best, score = t, ts
    return best


def table_duration(title: str, artist: str) -> tuple[float | None, bool]:
    best = table_entry(title, artist)
    return (float(best["seconds"]), bool(best.get("confirmed"))) if best else (None, False)


def table_slot(title: str, artist: str) -> int:
    best = table_entry(title, artist)
    return int(best.get("slot", 0)) if best else 0


def pinned_break(ros_path: str, slot_id: str) -> dict | None:
    """First pinned break {from:{title,artist}, to:{title,artist}} of run-of-show item `slot_id`."""
    p = Path(ros_path)
    if not p.is_absolute():
        p = REPO / p
    items = json.loads(p.read_text(encoding="utf-8")).get("items", [])
    for it in items:
        if str(it.get("id")) == str(slot_id):
            br = it.get("breaks") or []
            return br[0] if br else None
    return None


def fetch_events(event_key: str, since: str = "", kinds: list[str] | None = None) -> list[dict]:
    since_iso = parse_when(since).isoformat() if since else ""
    return dj_supabase.helper_events(event_key, since_iso, kinds)


def latest_go_live(rows: list[dict]) -> dt.datetime | None:
    g = [r for r in rows if r["kind"] == "go_live"]
    return parse_when(g[-1]["at"]) if g else None


def find_anchor(rows: list[dict], anchor: str, artist: str = "") -> dict | None:
    """Latest track_change since the latest go_live whose 'title -- artist' loosely matches."""
    gl = latest_go_live(rows)
    na, nart = norm(anchor), norm(artist)
    hit = None
    for r in rows:
        if r["kind"] != "track_change":
            continue
        if gl and parse_when(r["at"]) < gl:
            continue
        hay = norm(r.get("title") or "") + "|" + norm(r.get("artist") or "")
        if na and na not in hay and not loose(norm(r.get("title") or ""), na):
            continue
        if nart and nart not in norm(r.get("artist") or ""):
            continue
        hit = r
    return hit


def anchor_duration(row: dict) -> tuple[float | None, str]:
    m = re.search(r"duration=([0-9.]+)", row.get("detail") or "")
    if m:
        return float(m.group(1)), "helper (duration table on the PC)"
    d, ok = table_duration(row.get("title") or "", row.get("artist") or "")
    return d, ("box duration table" + ("" if ok else ", UNCONFIRMED")) if d else "unknown"


def predecessor_playing(event_key: str) -> tuple[bool, str]:
    """Is the most recent track the helper reported (since Go Live) still playing by its predicted length?"""
    try:
        rows = fetch_events(event_key, kinds=["go_live", "track_change"])
    except Exception as e:
        return False, f"telemetry read failed: {e}"
    gl = latest_go_live(rows)
    tracks = [r for r in rows if r["kind"] == "track_change" and not (gl and parse_when(r["at"]) < gl)]
    if not tracks:
        return False, "no track reported yet"
    tracks.sort(key=event_time)
    r = tracks[-1]
    d, _src = anchor_duration(r)
    if d is None:
        return False, f"{r.get('title')} (length unknown)"
    end = event_time(r) + dt.timedelta(seconds=d)
    left = (end - now()).total_seconds()
    return left > -3.0, f"{r.get('title')} -- {r.get('artist')} (predicted end {end.strftime('%H:%M:%S')}, {left:+.0f} s)"


CUT_SLOTS = {3, 21}          # Cole's opener (cut at the mid-clip skip) and Cole's Silent Night bit (cut)
SN_BIT_PLAYED_S = 27.0
_CUT_CACHE: dict[str, dict[int, float]] = {}


def event_time(row: dict) -> dt.datetime:
    """The row's OWN event timestamp (`at`, the PC wall clock when it happened), never `received_at`.
    Rows reached the database up to 23 s late during spots in dry run 3."""
    return parse_when(row["at"])


def cut_estimates(ros_path: str) -> dict[int, float]:
    """Table slots that are cut short by the helper, with an estimate of their as-played length.
    Slot 3 (Cole's opener): after_seconds (90) + the mid-clip Next at clip D - hit + latency - margin.
    Slot 21 (Cole's Silent Night bit): about 27 s as played."""
    key = str(ros_path)
    if key in _CUT_CACHE:
        return dict(_CUT_CACHE[key])
    out: dict[int, float] = {}
    p = Path(ros_path)
    if not p.is_absolute():
        p = REPO / p
    try:
        items = json.loads(p.read_text(encoding="utf-8")).get("items", [])
    except Exception:
        items = []
    for it in items:
        trig, sk = it.get("trigger") or {}, it.get("skip_next")
        if not sk or trig.get("after_seconds") is None:
            continue
        sl = table_slot(trig.get("title", ""), trig.get("artist", ""))
        if sl <= 0:
            continue
        f = it.get("file") or it.get("fallback") or ""
        try:
            d = duration(REPO / f) if f else 0.0
        except Exception:
            d = 0.0
        if d <= 0:
            d = 55.69                                   # spot 1 v2c mixed length
        skip_at = max(1.0, d - float(sk.get("hit_seconds", 23.0)) - float(sk.get("margin_seconds", 0.4)))
        out[sl] = float(trig["after_seconds"]) + skip_at
    if 21 in CUT_SLOTS:
        out.setdefault(21, SN_BIT_PLAYED_S)
    _CUT_CACHE[key] = dict(out)
    return out


def track_starts(rows: list[dict], max_slot: int) -> list[tuple[int, dt.datetime, dict]]:
    """(slot, event time, row) for track_change rows since the latest go_live, in event-time order, slots 1..max_slot.
    Songs after the pinned 'leaves' song (and stray earlier songs such as a paused leftover at Go Live) are dropped."""
    gl = latest_go_live(rows)
    out = []
    for r in rows:
        if r.get("kind") != "track_change":
            continue
        t = event_time(r)
        if gl and t < gl:
            continue
        sl = table_slot(r.get("title") or "", r.get("artist") or "")
        if 0 < sl <= max_slot:
            out.append((sl, t, r))
    out.sort(key=lambda x: x[1])
    return out


# ---------------------------------------------------------------------------- overtime + dropped slots (Dec 16 2026)

OT_PREV_SPOT = {"OT2": "OT1", "OT4": "OT3"}   # overtime live board -> the overtime spot right before it
OT_SONGS_AFTER = 2                              # run-of-show min_songs: an OT item fires at the next break once 2 songs played
FINAL_SEGMENT_FIRST_SLOT = 32                    # AFROPIANO Last Christmas, the 1st-bingo jump target
SPOT13_LEAVES_SLOT = 30                          # Heatmiser


def _since_go_live(rows: list[dict]) -> list[dict]:
    gl = latest_go_live(rows)
    out = [r for r in rows if not (gl and event_time(r) < gl and r.get("kind") != "go_live")]
    out.sort(key=event_time)
    return out


def _row_slot(r: dict) -> int:
    return table_slot(r.get("title") or "", r.get("artist") or "")


def slot13_dropped(rows: list[dict]) -> str:
    """Spot 13 (Heatmiser -> A Mad Russian's, on_miss 'skip') is dropped once the show is past the buffer tail without
    Heatmiser having played: the 1st-bingo jump lands on Last Christmas (slot 32). Returns why, or ''."""
    rows = _since_go_live(rows)
    # Dec 17, 2026 (story map confirmed, Jeff t420u): spot 13 moved to Ben Rector -> Egzod Carol and is no longer
    # on_miss 'skip', so it is never reported dropped.
    try:
        items = json.loads((REPO / "helper/run-of-show.json").read_text(encoding="utf-8")).get("items", [])
        s13 = next((it for it in items if str(it.get("id")) == "13"), {})
        if str(s13.get("on_miss", "")).lower() != "skip":
            return ""
    except Exception:
        pass
    if any(r.get("kind") == "spot_start" and str(r.get("slot") or "") == "13" for r in rows):
        return ""
    tracks = [r for r in rows if r.get("kind") == "track_change"]
    if any(_row_slot(r) == SPOT13_LEAVES_SLOT for r in tracks):
        return ""
    later = [r for r in tracks if _row_slot(r) >= FINAL_SEGMENT_FIRST_SLOT]
    if not later:
        return ""
    r = later[0]
    return (f"{DROPPED_PREFIX} spot 13 is dropped: {r.get('title')} started {event_time(r).strftime('%H:%M:%S')} "
            f"(final segment, after the 1st-bingo jump) and Heatmiser never played. Do not publish slot 13; "
            f"start the slot-14 wait now.")


def _song_len(r: dict, cuts: dict[int, float]) -> float | None:
    sl = _row_slot(r)
    d, _src = anchor_duration(r)
    if d is None:
        return None
    if sl in cuts:
        return min(cuts[sl], d)
    return d


def overtime_wake(a, rows: list[dict] | None = None) -> tuple[dt.datetime | None, str]:
    """Wake for an overtime live board (OT2 after OT1, OT4 after OT3).

    An any_break item fires (5.9 s before the end) at the break after the 2nd song since the previous spot: after OT1
    (ducked near the end of a song) the song it ducks into plays, then the next song ends with the OT2 break. Songs that
    START after OT1's spot_start: the 1st is the song OT1 ducked into, the 2nd is the 'leaves' song L of the OT board. Predicted end of L = start(L) + length(L), or, before L starts,
    start(1st) + length(1st) + length(L) (L is the playlist song after the 1st, final segment order 32-35 looping).
    Before the previous spot has ended: no target (keep waiting)."""
    slot = str(a.pin_slot).upper()
    prev = OT_PREV_SPOT[slot]
    if rows is None:
        try:
            rows = fetch_events(a.event_key, kinds=["go_live", "track_change", "spot_start", "spot_end"])
        except Exception as e:
            return None, f"telemetry read failed: {e}"
    rows = _since_go_live(rows)
    ends = [r for r in rows if r.get("kind") == "spot_end" and str(r.get("slot") or "").upper() == prev]
    starts_prev = [r for r in rows if r.get("kind") == "spot_start" and str(r.get("slot") or "").upper() == prev]
    if not ends and not starts_prev:
        return None, f"{prev} has not played yet (telemetry spot_end slot {prev}); {slot} fires 2 songs after {prev}"
    cuts = cut_estimates(a.ros)
    by_slot = {int(t.get("slot", 0)): t for t in track_table()}
    tracks = [r for r in rows if r.get("kind") == "track_change"]

    def collapse(seq_in: list[dict]) -> list[dict]:
        seq: list[dict] = []
        for r in seq_in:
            if seq and _row_slot(r) == _row_slot(seq[-1]) and (event_time(r) - event_time(seq[-1])).total_seconds() < 5:
                continue
            seq.append(r)
        return seq

    # Songs that start after the previous OT spot started: the 1st is the song it ducked into, the 2nd is the
    # 'leaves' song of this board. Fallback without spot_start: the 1st song starting after the previous spot_end.
    if starts_prev:
        ref = event_time(starts_prev[-1])
        seq = collapse([r for r in tracks if event_time(r) > ref])
        idx_leaves = 1
        ref_txt = f"{prev} started {ref.strftime('%H:%M:%S')}"
    else:
        ref = event_time(ends[-1])
        seq = collapse([r for r in tracks if event_time(r) > ref])
        idx_leaves = 0
        ref_txt = f"{prev} ended {ref.strftime('%H:%M:%S')}"
    if len(seq) > idx_leaves:
        L = seq[idx_leaves]
        d = _song_len(L, cuts)
        if d is None:
            return None, f"length of {L.get('title')} unknown"
        end = event_time(L) + dt.timedelta(seconds=d)
        how = f"{L.get('title')} started {event_time(L).strftime('%H:%M:%S')} (its own start) + {d:.1f}s"
    elif idx_leaves == 1 and len(seq) == 1:
        first = seq[0]
        d1 = _song_len(first, cuts)
        s1 = _row_slot(first)
        nxt = s1 + 1 if 0 < s1 < 35 else 32
        t2 = by_slot.get(nxt)
        if d1 is None or not t2:
            return None, f"cannot predict the song after {first.get('title')}"
        d2 = float(t2["seconds"])
        end = event_time(first) + dt.timedelta(seconds=d1 + d2)
        how = (f"{first.get('title')} started {event_time(first).strftime('%H:%M:%S')} + {d1:.1f}s + next song "
               f"{t2.get('title')} {d2:.1f}s (predicted)")
    else:
        return None, f"{ref_txt}; the song before the {slot} break has not started yet"
    fire = end - dt.timedelta(seconds=a.fire_lead)
    wake = fire - dt.timedelta(seconds=a.pipeline + a.margin)
    return wake, (f"overtime {slot} after {prev} ({ref_txt}): {how} = predicted end {end.strftime('%H:%M:%S')}; "
                  f"spot fires {fire.strftime('%H:%M:%S')} (end - {a.fire_lead:g} s); "
                  f"wake = fire - {a.pipeline:g} s pipeline - {a.margin:g} s margin (telemetry)")


def pinned_wake(a, rows: list[dict] | None = None) -> tuple[dt.datetime | None, str]:
    """Wake time from the slot's PINNED song break (no gap math).

    Predicted end of the 'leaves' song L:
      * anchor = the LATEST track start at or before L (prefer L's own start once it has started);
      * for every song from the anchor through L: if the telemetry has the next song's start, that song's
        played length is next start - this start (so a cut song such as Cole's opener counts its real
        ~2:11, not the 192 s table length); otherwise the table length, or the cut estimate if the song
        is cut by the helper and has no next start yet.
    Fire F = end - fire_lead. Wake = F - pipeline - margin.
    Rows are timed by their own `at`. Returns (None, why) when telemetry has no usable start yet.
    """
    if str(a.pin_slot).upper() in OT_PREV_SPOT and not pinned_break(a.ros, a.pin_slot):
        return overtime_wake(a, rows)   # only for an unpinned (any_break) overtime board; pinned OT boards use their break
    br = pinned_break(a.ros, a.pin_slot)
    if not br:
        return None, f"slot {a.pin_slot} has no pinned break in {a.ros}"
    fr, to = br["from"], br.get("to") or {}
    L = table_slot(fr.get("title", ""), fr.get("artist", ""))
    if L <= 0:
        return None, f"pinned 'from' song {fr} is not in the duration table"
    if rows is None:
        try:
            rows = fetch_events(a.event_key, kinds=["go_live", "track_change", "spot_start"])
        except Exception as e:
            return None, f"telemetry read failed: {e}"
    if str(a.pin_slot) == "13":
        why = slot13_dropped(rows)
        if why:
            return None, why
    starts = track_starts(rows, L)
    if not starts:
        return None, "no track start at or before the pinned song in telemetry yet"
    # latest start (by event time) whose slot is the highest seen so far and <= L
    top = max(sl for sl, _, _ in starts)
    anchor_i = max((i for i in range(len(starts)) if starts[i][0] == top), key=lambda i: starts[i][1])
    a_slot, a_start, a_row = starts[anchor_i]
    by_slot = {int(t.get("slot", 0)): t for t in track_table()}
    cuts = cut_estimates(a.ros)

    def next_start_after(i: int, slot: int) -> dt.datetime | None:
        for sl2, t2, _ in starts[i + 1:]:
            if sl2 > slot:
                return t2
        return None

    total = 0.0
    parts = []
    for sl in range(a_slot, L + 1):
        t = by_slot.get(sl)
        if not t:
            return None, f"table slot {sl} missing"
        # index of the (latest) start of this slot at/after the anchor
        idx = None
        for i in range(anchor_i, len(starts)):
            if starts[i][0] == sl:
                idx = i
        nxt = next_start_after(idx, sl) if idx is not None else None
        if sl < L and nxt is not None and idx is not None:
            d = (nxt - starts[idx][1]).total_seconds()
            parts.append(f"slot {sl} {d:.1f}s actual")
        elif sl in cuts:
            d = min(cuts[sl], float(t["seconds"]))
            parts.append(f"slot {sl} {d:.1f}s cut estimate")
        else:
            d = float(t["seconds"])
            parts.append(f"slot {sl} {d:.1f}s table")
        total += d
    end = a_start + dt.timedelta(seconds=total)
    fire = end - dt.timedelta(seconds=a.fire_lead)
    wake = fire - dt.timedelta(seconds=a.pipeline + a.margin)
    own = " (its own start)" if a_slot == L else ""
    return wake, (f"pinned break {fr.get('title')} -> {to.get('title')}: {a_row.get('title')} started "
                  f"{a_start.strftime('%H:%M:%S.%f')[:-3]}{own} + {', '.join(parts)} = predicted end {end.strftime('%H:%M:%S')}; "
                  f"spot fires {fire.strftime('%H:%M:%S')} (end - {a.fire_lead:g} s); "
                  f"wake = fire - {a.pipeline:g} s pipeline - {a.margin:g} s margin (telemetry)")


DROPPED_PREFIX = "DROPPED:"


def compute_wake(a) -> tuple[dt.datetime | None, str]:
    """Returns (target, how). Anchor on a real track start when telemetry has it, else Go Live offset.
    how starts with DROPPED_PREFIX when the pinned slot can no longer play (slot 13 skipped by the 1st-bingo jump)."""
    if getattr(a, "pin_slot", None):
        t, how = pinned_wake(a)
        if t is not None:
            return t, how
        if how.startswith(DROPPED_PREFIX):
            return None, how
        print(f"(pinned wake: {how})", file=sys.stderr)
    if getattr(a, "anchor", None):
        try:
            rows = fetch_events(a.event_key, kinds=["go_live", "track_change"])
        except Exception as e:
            rows = []
            print(f"(telemetry read failed: {e})", file=sys.stderr)
        r = find_anchor(rows, a.anchor, a.anchor_artist or "")
        if r:
            start = parse_when(r["at"])
            label = f"{r.get('title')} -- {r.get('artist')} started {start.strftime('%H:%M:%S.%f')[:-3]}"
            if a.after is not None:
                return start + dt.timedelta(seconds=a.after), f"{a.after:.0f} s after {label} (telemetry)"
            if a.before_end is not None:
                d, src = anchor_duration(r)
                if d is not None:
                    end = start + dt.timedelta(seconds=d)
                    return end - dt.timedelta(seconds=a.before_end), f"{a.before_end:.0f} s before the predicted end {end.strftime('%H:%M:%S')} of {label}; length {d:.1f}s from {src}"
                return None, f"{label} but its length is unknown"
    if getattr(a, "fallback_go_live", None) and getattr(a, "fallback_offset", None):
        gl = parse_when(a.fallback_go_live)
        off = parse_offset(a.fallback_offset)
        return gl + dt.timedelta(seconds=off), f"FALLBACK: Go Live {gl.strftime('%H:%M:%S')} + {a.fallback_offset} (no telemetry anchor yet)"
    if getattr(a, "fallback_offset", None):
        try:
            gl = latest_go_live(fetch_events(a.event_key, kinds=["go_live"]))
        except Exception:
            gl = None
        if gl:
            return gl + dt.timedelta(seconds=parse_offset(a.fallback_offset)), f"FALLBACK: helper go_live {gl.strftime('%H:%M:%S')} + {a.fallback_offset}"
    return None, "no anchor and no fallback"


def cmd_events(a) -> int:
    kinds = None if a.all else ["go_live", "track_change", "spot_start", "spot_end", "clip_seen", "clip_played", "sync_error"]
    rows = fetch_events(a.event_key, a.since or "", kinds)
    if not rows:
        print(f"No helper telemetry for {a.event_key}{' since ' + a.since if a.since else ''}.")
    for r in rows:
        at = parse_when(r["at"])
        rec = parse_when(r["received_at"]).astimezone(at.tzinfo)
        lag = (rec - at).total_seconds()
        what = f"{r.get('title') or ''}{' -- ' + r['artist'] if r.get('artist') else ''}"
        if r["kind"] == "track_change":
            d, src = anchor_duration(r)
            end = f"  ends ~{(at + dt.timedelta(seconds=d)).strftime('%H:%M:%S')} ({d:.0f}s)" if d else "  (length unknown)"
            print(f"{at.strftime('%H:%M:%S.%f')[:-3]}  TRACK START  {what}{end}   [{(r.get('detail') or '')[:80]}] +{lag:.1f}s to db")
        else:
            slot = f" slot {r['slot']}" if r.get("slot") else ""
            print(f"{at.strftime('%H:%M:%S.%f')[:-3]}  {r['kind'].upper():<11}{slot}  {what}  {(r.get('detail') or '')[:140]}  +{lag:.1f}s to db")
    try:
        hb = dj_supabase.helper_events(a.event_key, "", ["heartbeat"], limit=1000)
        if hb:
            last = parse_when(hb[-1]["at"])
            print(f"-- last heartbeat {last.strftime('%H:%M:%S')} ({(now() - last).total_seconds():.0f} s ago): {(hb[-1].get('detail') or '')[:160]}")
        else:
            print("-- no heartbeats yet")
    except Exception as e:
        print(f"-- heartbeat read failed: {e}")
    return 0


def cmd_wake_time(a) -> int:
    t, how = compute_wake(a)
    if t is None and how.startswith(DROPPED_PREFIX):
        print(f"SLOT {a.pin_slot} DROPPED -- {how[len(DROPPED_PREFIX):].strip()}")
        return 6
    if t is None:
        print(f"No wake time: {how}")
        return 2
    print(f"WAKE AT {t.strftime('%H:%M:%S.%f')[:-3]} {t.strftime('%Z')} ({(t - now()).total_seconds():+.0f} s from now) -- {how}")
    return 0


FINE_POLL_S = 2.0        # telemetry poll interval in the last minute before the target
FINE_WINDOW_S = 60.0
FALLBACK_EXTEND_CAP_S = 60.0   # never wait more than this past a fallback target


def cmd_wait_until(a) -> int:
    """Sleep until the target. With --anchor the target comes from a REAL track start in the helper's telemetry.

    Dry run 2 lesson: the Go Live + offset fallback fired 13 s before the anchor track even started. So:
      * telemetry is re-polled every --recheck s, and every ~2 s in the last minute before the target;
      * when a FALLBACK target arrives and the anchor row is still missing while the previous track is still
        playing (by its predicted length), keep waiting for the anchor (hard cap +60 s past the fallback).
    prepare -> TTS must follow immediately (the 66 s gap in dry run 2 was manual): see the NEXT line prepare prints.
    """
    def target_now():
        if a.time:
            return parse_when(a.time), f"wall clock {a.time}"
        return compute_wake(a)
    t, how = target_now()
    if how.startswith(DROPPED_PREFIX):
        print(f"SLOT {a.pin_slot} DROPPED -- {how[len(DROPPED_PREFIX):].strip()}", flush=True)
        return 6
    print(f"waiting: target {t.strftime('%H:%M:%S.%f')[:-3] if t else '?'} -- {how}", flush=True)
    last_check = time.monotonic()
    last_print = 0.0
    extended = False
    fallback_t = None
    while True:
        cur = now()
        anchored = "telemetry" in how
        left = (t - cur).total_seconds() if t else 60.0
        interval = FINE_POLL_S if (t is None or left <= FINE_WINDOW_S) else a.recheck
        # Re-read telemetry even after anchoring (dry run 3: the wait latched onto the pre-show JW start and
        # never moved to Faith Noel / Relient K / Jingle Bell Rock, so the wake was ~56 s late).
        if not a.time and time.monotonic() - last_check >= interval:
            last_check = time.monotonic()
            t2, how2 = target_now()
            if how2.startswith(DROPPED_PREFIX):
                print(f"SLOT {a.pin_slot} DROPPED -- {how2[len(DROPPED_PREFIX):].strip()}", flush=True)
                return 6
            if t2 is not None and (t is None or abs((t2 - t).total_seconds()) > 0.5 or how2 != how):
                if "FALLBACK" in how and "telemetry" in how2:
                    extended = False
                print(f"retarget: {t2.strftime('%H:%M:%S.%f')[:-3]} -- {how2}", flush=True)
                t, how = t2, how2
                anchored = "telemetry" in how
        if t is not None and cur >= t:
            if a.time or anchored or not (getattr(a, "anchor", None) or getattr(a, "pin_slot", None)):
                break
            # A fallback target with no anchor row yet: wait while the previous track is still playing.
            if fallback_t is None:
                fallback_t = t
            over = (cur - fallback_t).total_seconds()
            playing, desc = predecessor_playing(a.event_key)
            if playing and over < FALLBACK_EXTEND_CAP_S:
                if not extended:
                    extended = True
                    print(f"  fallback target reached, anchor not seen yet and {desc} is still playing: waiting for the anchor (cap +{FALLBACK_EXTEND_CAP_S:.0f} s, polling every {FINE_POLL_S:.0f} s)", flush=True)
                last_check = time.monotonic() - FINE_POLL_S      # force the retarget poll on the next pass
                time.sleep(FINE_POLL_S / 2)
                continue
            if playing:
                print(f"  cap reached: still no anchor {over:.0f} s past the fallback; waking on the fallback anyway ({desc})", flush=True)
            break
        left = (t - cur).total_seconds() if t else 60.0
        if time.monotonic() - last_print >= 60:
            print(f"  {cur.strftime('%H:%M:%S')}  {left:.0f} s to go", flush=True)
            last_print = time.monotonic()
        time.sleep(max(0.01, min(left - 0.02 if left > 0.05 else 0.01, 1.0, interval)))
    actual = now()
    drift = (actual - t).total_seconds()
    extra = f" (waited {(actual - fallback_t).total_seconds():+.1f} s past the fallback target for the anchor)" if fallback_t is not None else ""
    print(f"WAKE target={t.isoformat(timespec='milliseconds')} actual={actual.isoformat(timespec='milliseconds')} drift={drift:+.3f} s -- {how}{extra}", flush=True)
    if a.then_prepare:
        a.wake_at = actual.isoformat()
        a.wake_note = f"wait-until: {how}; drift {drift:+.3f} s"
        return cmd_prepare(a)
    return 0


def _clip_name(row_or_detail: str) -> str:
    m = re.search(r"(next-[A-Za-z0-9\-]+\.mp3)", row_or_detail or "")
    return m.group(1) if m else ""


def _final_clip_name(row_or_detail: str) -> str:
    m = re.search(r"((?:15|next)-[A-Za-z0-9\-]+\.mp3)", row_or_detail or "")
    return m.group(1) if m else ""


COVERS = {"12": (1, 2), "23": (2, 3), "123": (1, 2, 3)}
VARIANT_LABEL = {"12": "1st+2nd", "23": "2nd+3rd", "123": "1st+2nd+3rd"}


def bingo_picture(event_key: str, clips: list[dict], events: list[dict]) -> dict:
    """Replay the helper's slot 'next' / final clip rules from dj_live_clips + dj_helper_events telemetry.
    Each started clip covers the bingos of its variant (a normal slot next clip = the next one, slot 15 = the 3rd)."""
    gl = latest_go_live(events)
    ev = [e for e in events if gl is None or parse_when(e["at"]) >= gl]
    rows, finals = [], []
    for c in clips:
        slot = str(c.get("slot"))
        if str(c.get("event_key", event_key)) != event_key or slot not in ("next", "15"):
            continue
        name = _final_clip_name(str(c.get("url") or c.get("file") or ""))
        if not name:
            continue
        created = parse_when(str(c["created_at"]))
        if gl is not None and created < gl - dt.timedelta(minutes=30):
            continue   # leftover from an earlier run of this key
        (rows if slot == "next" and name.startswith("next-") else finals).append({"name": name, "created": created, "slot": slot})
    rows.sort(key=lambda r: r["created"])
    finals.sort(key=lambda r: r["created"])

    def started_at(name: str):
        best = None
        for e in ev:
            d = str(e.get("detail") or "")
            hit = (e["kind"] == "clip_played" and name in d) or \
                  (e["kind"] == "spot_start" and (name in d or ("GAME OVER" in d and name in d))) or \
                  (e["kind"] == "spot_end" and name in d and "played=True" in d)
            if hit:
                t = parse_when(e["at"])
                if best is None or t < best:
                    best = t
        return best

    for r in rows + finals:
        r["started"] = started_at(r["name"])
    played = [r for r in rows + finals if r["started"] is not None]
    played.sort(key=lambda r: r["started"])
    covered: set[int] = set()
    dropped = []
    seq = []
    for r in played:
        info = combined_info(r["name"])
        if info and info[1] in [p["name"] for p in played if p["started"] <= r["started"] and p is not r and p["name"] == info[1]]:
            # the clip it replaces had started before this combined clip played: the helper dropped it
            dropped.append(r)
            continue
        if info:
            cov = [k for k in COVERS[info[0]] if k not in covered]
        elif r["slot"] == "15":
            cov = [3]
        else:
            n = len([k for k in covered if k in (1, 2)])
            cov = [min(n + 1, 2)]
        covered.update(cov)
        r["covers"] = cov
        seq.append(r)
    # a combined clip that names an already-played clip is dropped even if it never starts
    for r in rows:
        info = combined_info(r["name"])
        if info and r["started"] is None and r not in dropped:
            sup = [p for p in played if p["name"] == info[1]]
            if sup:
                dropped.append(r)
    waiting = []
    newer_waiting_final = [f for f in finals if f["started"] is None]
    for r in rows:
        if r["started"] is not None or r in dropped:
            continue
        info = combined_info(r["name"])
        if info and info[0] in ("23", "123"):
            continue   # handled as a waiting final below
        newer = [q for q in rows if q["created"] > r["created"] and q["started"] is None and q not in dropped
                 and not (combined_info(q["name"]) and combined_info(q["name"])[0] in ("23", "123"))]
        if newer:
            continue   # superseded by a newer waiting clip (newest wins)
        waiting.append(r)
    waiting_final = [r for r in rows if r["started"] is None and r not in dropped and combined_info(r["name"])
                     and combined_info(r["name"])[0] in ("23", "123")] + newer_waiting_final
    return {"gl": gl, "rows": rows, "finals": finals, "played": played, "dropped": dropped, "covered": covered,
            "waiting": waiting, "waiting_final": waiting_final, "seq": seq}


def route_bingo_slot(event_key: str, slot: str, combined_supersedes: str | None, clips: list[dict], events: list[dict],
                     locked: int | None = None) -> tuple[str, list[str], bool]:
    """Publish auto-route (Jeff t402u/t403u): a normal slot 'next' bingo clip that would be the 3rd bingo goes to slot 15 (game over).
    Counts the bingos already announced or queued for this event key the way the helper does (bingo_picture: played clips cover
    their bingos, a combined clip its variant; plus the newest waiting slot 'next' clip). locked = locked cards on the leaderboard
    (None = not checked). Returns (slot, notes, ok); ok False = refuse to publish (notes say why and what to do)."""
    if slot != "next" or combined_supersedes:
        return slot, [], True   # board slots, slot 15 and combined clips (c12/c23/c123 already follow the helper's rules) are unchanged
    p = bingo_picture(event_key, clips, events)
    prior = 0
    for r in p["seq"]:
        info = combined_info(r["name"])
        prior += len(COVERS[info[0]]) if info else 1
    # waiting = not started and not superseded: drop clips a combined clip replaces, and clips older than the newest played slot 'next' clip
    replaced = {combined_info(r["name"])[1] for r in p["rows"] if combined_info(r["name"])}
    newest_played = max([r["created"] for r in p["seq"] if r["slot"] == "next"], default=None)
    waiting = [r for r in p["waiting"] if r["name"] not in replaced and (newest_played is None or r["created"] > newest_played)]
    queued = len(waiting)
    notes = [f"bingo count for {event_key}: {prior} announced, {queued} slot 'next' clip(s) waiting, "
             f"{len(p['waiting_final'])} 3rd-bingo clip(s) waiting" + (f"; leaderboard: {locked} locked card(s)" if locked is not None else "")]
    if p["waiting_final"]:
        names = ", ".join(r["name"] for r in p["waiting_final"])
        return slot, notes + [f"REFUSED: a 3rd-bingo clip is already waiting ({names}). Do not publish another slot 'next' clip; "
                              "to replace the 3rd-bingo clip, publish it to slot 15 (--slot 15)."], False
    ordinal = prior + queued + 1
    if ordinal >= 3 and queued:
        names = ", ".join(r["name"] for r in waiting)
        return slot, notes + [f"REFUSED: this would be bingo #{ordinal} (the 3rd), but slot 'next' clip {names} has not played yet. A slot 15 clip "
                              "would play before it (game over) and it would never air. Publish a combined 2nd+3rd clip instead "
                              "(bingo-status --for 3rd), or rerun once it has played (telemetry can lag about 20 s)."], False
    if ordinal < 3:
        if locked is not None and locked >= 3:
            notes.append(f"WARNING: the leaderboard shows {locked} locked cards but this clip is only bingo #{ordinal}: "
                         "if the 2nd and 3rd bingo landed together, a combined 2nd+3rd clip may be needed (bingo-status --for 3rd).")
        return slot, notes, True
    if locked is not None and locked < 3:
        return slot, notes + [f"REFUSED: by the clip count this is bingo #{ordinal} (the 3rd: game over), but the leaderboard shows only "
                              f"{locked} locked card(s). If this is a re-record of the 2nd bingo, rerun with --no-auto-route; "
                              "if it really is the 3rd bingo, publish with --slot 15."], False
    notes += ["", "!" * 78,
              f"!!! AUTO-ROUTE: this is bingo #{ordinal} = the 3rd bingo (game over). Publishing to SLOT 15, not slot 'next'. !!!",
              "!!! The helper plays it as game over: prefix + 3rd-bingo tail, then the awards jump.                       !!!",
              "!" * 78, ""]
    return "15", notes, True


def _combo_text_cmd(variant: str) -> str:
    if variant == "12":
        return 'python3 tools/live_update.py bingo-text combined --first-team "<1st team>" --second-team "<2nd team>"'
    if variant == "23":
        return 'python3 tools/live_update.py bingo-text combined23 --second-team "<2nd team>" --third-team "<3rd team>"'
    return 'python3 tools/live_update.py bingo-text combined123 --first-team "<1st team>" --second-team "<2nd team>" --third-team "<3rd team>"'


def bingo_status(event_key: str, clips: list[dict], events: list[dict], for_bingo: str = "2nd") -> tuple[str, list[str]]:
    """Decide from dj_live_clips rows + dj_helper_events telemetry what is waiting and what to record.
    for_bingo '2nd' (default): 2nd-bingo confirmation. '3rd': 3rd-bingo confirmation (combined 2nd+3rd / 1st+2nd+3rd).
    verdict: PLAYED | WAITING | RACE | COMBINED_WAITING | COMBINED_PLAYED | SECOND_PLAYED | SECOND_WAITING |
             THIRD_DONE | THIRD_WAITING | NONE | UNKNOWN."""
    lines: list[str] = []
    p = bingo_picture(event_key, clips, events)
    gl = p["gl"]
    if gl is not None:
        lines.append(f"latest go_live for {event_key}: {gl.strftime('%H:%M:%S')} (events before it are ignored)")
    rows, finals = p["rows"], p["finals"]
    if not rows and not finals:
        return "NONE", lines + ["No slot 'next' clip is published for this event key: no 1st bingo yet."]
    normal = [r for r in rows if not combined_info(r["name"])]
    if not normal:
        return "UNKNOWN", lines + ["Only combined clip(s) are published as slot 'next'; cannot find the 1st-bingo clip."]
    first = normal[0]

    def stamp(r):
        return r["started"].strftime("%H:%M:%S") if r["started"] else ""

    for r in rows + finals:
        info = combined_info(r["name"])
        if info:
            kind = f"combined {VARIANT_LABEL[info[0]]}"
        elif r["slot"] == "15":
            kind = "3rd bingo (final)"
        else:
            kind = "1st bingo" if r is first else "next clip"
        state = ("DROPPED (lost the race)" if r in p["dropped"] and r["started"] is None else
                 f"started at {stamp(r)}" if r["started"] and r not in p["dropped"] else
                 "started but DROPPED (lost the race)" if r["started"] else "not started")
        lines.append(f"  slot {r['slot']} {kind}: {r['name']} published {r['created'].strftime('%H:%M:%S')} -> {state}")
    covered = p["covered"]
    lines.append("Announced so far: " + (", ".join(f"{k}{'st' if k == 1 else 'nd' if k == 2 else 'rd'}" for k in sorted(covered)) or "none"))
    waiting = p["waiting"]
    w = waiting[-1] if waiting else None
    winfo = combined_info(w["name"]) if w else None
    pub = lambda target, variant: (f"Publish: python3 tools/live_update.py publish --run <run> --slot next --event-key {event_key} "
                                   f"--combined-supersedes {target}" + (f" --combined-variant {variant}" if variant != "12" else "") + " --url '<url>'")

    if for_bingo == "3rd":
        lost = [r for r in p["dropped"] if combined_info(r["name"])[0] in ("23", "123")]
        if 3 in covered:
            return "THIRD_DONE", lines + ["The 3rd bingo already played (game over). Do not publish another."]
        if p["waiting_final"]:
            f = p["waiting_final"][-1]
            return "THIRD_WAITING", lines + [f"A 3rd-bingo clip {f['name']} is already published and waiting. Do not publish another."]
        if lost:
            c = lost[-1]
            info = combined_info(c["name"])
            if info[0] == "123" and 2 not in covered:
                act = ("ACTION: the 2nd bingo is not announced either: publish a normal 2nd bingo (slot next, no --combined-supersedes), "
                       "then a normal 3rd bingo (slot 15, final) after the 2nd has played. The fallback is NOT automatic.")
            else:
                act = "ACTION: publish a normal 3rd bingo (slot 15, final, no --combined-supersedes). The fallback is NOT automatic."
            return "RACE", lines + [f"RACE: combined clip {c['name']} was published, but the clip it replaces ({info[1]}) had already started. The helper DROPS the combined clip (it will not play).",
                                    act]
        if 2 in covered:
            return "PLAYED", lines + ["1st and 2nd bingo PLAYED: record a normal 3rd bingo (slot 15, final)."]
        if w is None:
            return "UNKNOWN", lines + ["Nothing is waiting but the 2nd bingo is not announced. Check the helper log."]
        variant = "23" if 1 in covered else "123"
        what = ("2nd bingo WAITING" if variant == "23" else
                ("combined 1st+2nd bingo clip WAITING" if winfo else "1st bingo WAITING (2nd and 3rd also confirmed before it plays)"))
        ok = COMBINED_VARIANTS[variant][1]
        return "WAITING", lines + [f"{what}: record COMBINED {VARIANT_LABEL[variant]}",
                                   f"Superseded clip for the combined publish: {w['name']}",
                                   f"{'Approved' if ok else 'Draft'} combined text{'' if ok else ' (NOT approved)'}: {_combo_text_cmd(variant)}",
                                   pub(w["name"], variant),
                                   "The combined clip is played by the helper as the 3rd bingo: game over + 3rd-bingo tail, then the awards jump."]
    # ---- 2nd-bingo confirmation (default; behaviour as before for the 1st+2nd case)
    lost = [r for r in p["dropped"] if combined_info(r["name"])[0] == "12"]
    if 3 in covered or p["waiting_final"] and any(combined_info(f["name"]) for f in p["waiting_final"]):
        return "COMBINED_PLAYED" if 3 in covered else "COMBINED_WAITING", lines + ["A combined clip that includes the 3rd bingo is published. Do not publish another 2nd bingo."]
    if 2 in covered:
        if any(combined_info(r["name"]) for r in p["seq"]):
            return "COMBINED_PLAYED", lines + ["A combined 1st+2nd bingo clip already played: the 1st and 2nd bingo are both announced. Do not publish another 2nd bingo."]
        return "SECOND_PLAYED", lines + ["1st and 2nd bingo already PLAYED. Do not publish another 2nd bingo."]
    if 1 not in covered:
        if w is not None and winfo:
            return "COMBINED_WAITING", lines + [f"A combined clip {w['name']} is already published and waiting (replaces {winfo[1]}). Do not publish another."]
        if w is None:
            return "UNKNOWN", lines + ["Nothing is waiting and the 1st bingo is not announced. Check the helper log."]
        return "WAITING", lines + ["1st bingo WAITING: record COMBINED",
                                   f"Superseded clip for the combined publish: {w['name']}",
                                   f"{'Approved' if COMBINED_BINGO_DRAFT_APPROVED else 'Draft'} combined text{'' if COMBINED_BINGO_DRAFT_APPROVED else ' (NOT approved)'}: {_combo_text_cmd('12')}",
                                   pub(w["name"], "12")]
    # 1st announced, 2nd not
    if lost:
        c = lost[-1]
        sup = combined_info(c["name"])[1]
        later = [r for r in normal if r["started"] is None and r["created"] > c["created"]]
        if later or (w is not None):
            ln = later[-1]["name"] if later else w["name"]
            return "PLAYED", lines + ["1st bingo PLAYED: record a normal 2nd bingo",
                                      f"NOTE: combined clip {c['name']} lost the race and is dropped by the helper, but a later slot 'next' clip {ln} is already published."]
        return "RACE", lines + [f"RACE: combined clip {c['name']} was published, but the 1st-bingo clip {sup} had already started. The helper DROPS the combined clip (it will not play).",
                                "ACTION: publish a normal 2nd bingo (slot next, no --combined-supersedes). The fallback is NOT automatic."]
    out = ["1st bingo PLAYED: record a normal 2nd bingo"]
    if w is not None:
        return "SECOND_WAITING", lines + [out[0],
                                          f"NOTE: slot 'next' clip {w['name']} is published and not started yet (a 2nd bingo already waiting). If this is the 3rd-bingo confirmation, rerun with --for 3rd."]
    return "PLAYED", lines + out


def cmd_bingo_status(a) -> int:
    try:
        clips = dj_supabase.live_clips(a.event_key, limit=60)
        events = dj_supabase.helper_events(a.event_key, kinds=["go_live", "clip_seen", "clip_played", "spot_start", "spot_end"], limit=5000)
    except Exception as e:  # noqa: BLE001
        print(f"UNKNOWN: cannot read Supabase ({e}). Check the helper log on the PC before choosing.")
        return 3
    verdict, lines = bingo_status(a.event_key, clips, events, getattr(a, "for_bingo", "2nd"))
    for ln in lines:
        print(ln)
    if verdict == "NONE":
        print("NO 1st-BINGO CLIP published: if this is the 1st bingo, record the normal 1st bingo.")
    elif verdict == "UNKNOWN":
        print("UNKNOWN: check the helper log.")
    return 0


def main() -> int:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd", required=True)
    def common(sp):
        sp.add_argument("--run", default="dryrun-5", help="benchmark run name (log docs/benchmarks/<run>.log)")
        sp.add_argument("--log", default=None, help="explicit benchmark log path")
    sp = sub.add_parser("prepare"); common(sp)
    sp.add_argument("--slot", default="03")
    sp.add_argument("--event-key", default="clb-dryrun-5")
    sp.add_argument("--event-name", default=DEFAULT_EVENT_NAME)
    sp.add_argument("--outro", default=None, help="override the slot outro ('' for none)")
    sp.add_argument("--wake-at", default=None, help="ISO time the agent woke (default: now)")
    sp.add_argument("--wake-note", default="")
    sp.add_argument("--fresh", action="store_true", help="restart this run's benchmark clock")
    sp.add_argument("--text", default=None, help="custom live middle (Jeff riffs one on the night) instead of the template; "
                    "same checks (freshness hedge, opener differs from the previous clip, 394-char budget, capped words), outro appended")
    sp.set_defaults(fn=cmd_prepare)
    sp = sub.add_parser("mark"); common(sp)
    sp.add_argument("--step", required=True); sp.add_argument("--note", default="")
    sp.set_defaults(fn=cmd_mark)
    sp = sub.add_parser("publish"); common(sp)
    sp.add_argument("--slot", default="03")
    sp.add_argument("--event-key", default="clb-dryrun-5")
    sp.add_argument("--url", default=None, help="TTS audio URL (master_url / full_res_url)")
    sp.add_argument("--mp3", default=None, help="TTS mp3 already on disk")
    sp.add_argument("--fallback-url", default=None, help="ElevenLabs fallback_download_url: tried when --url fails")
    sp.add_argument("--from-file", default=None, help="existing FINISHED live clip (e.g. live/clb-dryrun-2/03-....mp3): published byte-for-byte, no leveling, no TTS")
    sp.add_argument("--dry-run", action="store_true", help="prepare the file and print the planned path + sha256; no git, no Supabase row, no benchmark marks")
    sp.add_argument("--text", default=None)
    sp.add_argument("--tts-note", default="")
    sp.add_argument("--no-publish", action="store_true", help="level only; no git, no GitHub")
    sp.add_argument("--verify-seconds", type=int, default=240)
    sp.add_argument("--combined-supersedes", default=None, help="combined 1st+2nd bingo clip (Jeff pt376u): file name of the waiting 1st-bingo clip it replaces (slot next)")
    sp.add_argument("--combined-variant", choices=["12", "23", "123"], default="12", help="with --combined-supersedes: 12 (1st+2nd, default), 23 (2nd+3rd), 123 (1st+2nd+3rd)")
    sp.add_argument("--event-name", default=None, help="slot next: leaderboard event name for the 3rd-bingo cross-check (locked cards), e.g. '2026 Penoyer Family Christmas Lights'")
    sp.add_argument("--no-auto-route", action="store_true", help="slot next: skip the 3rd-bingo auto-route to slot 15 (Jeff t402u/t403u); e.g. a re-record of the 2nd bingo")
    sp.set_defaults(fn=cmd_publish)
    def anchor_args(sp):
        sp.add_argument("--event-key", default="clb-dryrun-5")
        sp.add_argument("--anchor", default=None, help="track to anchor on (title and/or artist words, loose match)")
        sp.add_argument("--anchor-artist", default=None, help="optional artist filter for --anchor")
        g = sp.add_mutually_exclusive_group()
        g.add_argument("--after", type=float, default=None, help="seconds after the anchor track started")
        g.add_argument("--before-end", type=float, default=None, help="seconds before the anchor track's predicted end")
        sp.add_argument("--fallback-go-live", default=None, help="Go Live time HH:MM:SS (used when telemetry has no anchor)")
        sp.add_argument("--fallback-offset", default=None, help="offset from Go Live, e.g. 13:30")
        sp.add_argument("--pin-slot", default=None, help="run-of-show item id (e.g. 03): wake from that item's PINNED song break")
        sp.add_argument("--ros", default="helper/run-of-show.dryrun.json", help="run-of-show file with the pinned breaks (default: the dry run list; the night list is helper/run-of-show.json)")
        sp.add_argument("--fire-lead", type=float, default=5.9, help="seconds before the 'leaves' song's end that the helper fires (EarlyStartSeconds + its lead)")
        sp.add_argument("--pipeline", type=float, default=60.0, help="seconds from wake to the clip being visible to the helper (worst case: agent wake + draft 120, "
                        "board read 3, v4 generation 30, TTS download 20, level 3, push + Supabase row 10 = 186, rounded up; default 60, Jeff t421u Dec 17)")
        sp.add_argument("--margin", type=float, default=45.0, help="extra seconds: helper sync pickup before the fire (poll 20 + sync defer 8 + download 5), "
                        "telemetry lag 30, safety 60 (default 45; pipeline + margin = 105 s lead, Jeff t421u Dec 17; was 200 + 110 = 310)")
    sp = sub.add_parser("events"); common(sp)
    sp.add_argument("--event-key", default="clb-dryrun-5")
    sp.add_argument("--since", default=None, help="HH:MM[:SS] today or ISO")
    sp.add_argument("--all", action="store_true", help="include heartbeats")
    sp.set_defaults(fn=cmd_events)
    sp = sub.add_parser("wake-time"); common(sp); anchor_args(sp)
    sp.set_defaults(fn=cmd_wake_time)
    sp = sub.add_parser("wait-until"); common(sp); anchor_args(sp)
    sp.add_argument("time", nargs="?", default=None, help="HH:MM:SS today (local) or ISO; omit to use --anchor/--fallback-*")
    sp.add_argument("--recheck", type=float, default=15.0, help="seconds between telemetry re-checks while waiting")
    sp.add_argument("--then-prepare", action="store_true", help="run prepare immediately at wake (wake = actual wake time)")
    sp.add_argument("--slot", default="03")
    sp.add_argument("--event-name", default=DEFAULT_EVENT_NAME)
    sp.add_argument("--outro", default=None)
    sp.add_argument("--fresh", action="store_true")
    sp.set_defaults(fn=cmd_wait_until)
    sp = sub.add_parser("bingo-text", help="print the bingo live text with the team name in double quotes (Jeff t347u)")
    sp.add_argument("which", choices=["1st", "2nd", "3rd", "combined", "combined23", "combined123"])
    sp.add_argument("--team", default=None, help="team name for 1st/2nd/3rd")
    sp.add_argument("--first-team", default=None, help="combined / combined123: 1st-place team")
    sp.add_argument("--second-team", default=None, help="combined / combined23 / combined123: 2nd-place team")
    sp.add_argument("--third-team", default=None, help="combined23 / combined123: 3rd-place team")
    def _bingo_text_cmd(a):
        if a.which == "combined":
            if not (a.first_team and a.second_team):
                sys.exit("combined needs --first-team and --second-team")
            if not COMBINED_BINGO_DRAFT_APPROVED:
                print("DRAFT ONLY: the combined 1st+2nd bingo text is not approved by Jeff yet.", file=sys.stderr)
            print(combined_bingo_text(a.first_team, a.second_team))
            return 0
        if a.which == "combined23":
            if not (a.second_team and a.third_team):
                sys.exit("combined23 needs --second-team and --third-team")
            if not COMBINED_23_DRAFT_APPROVED:
                print("DRAFT ONLY: the combined 2nd+3rd bingo text is not approved by Jeff yet.", file=sys.stderr)
            print(combined_bingo_text("", a.second_team, a.third_team, "23"))
            return 0
        if a.which == "combined123":
            if not (a.first_team and a.second_team and a.third_team):
                sys.exit("combined123 needs --first-team, --second-team and --third-team")
            if not COMBINED_123_DRAFT_APPROVED:
                print("DRAFT ONLY: the combined 1st+2nd+3rd bingo text is not approved by Jeff yet.", file=sys.stderr)
            print(combined_bingo_text(a.first_team, a.second_team, a.third_team, "123"))
            return 0
        if not a.team:
            sys.exit("--team is required")
        print(bingo_text(a.which, a.team))
        return 0
    sp.set_defaults(fn=_bingo_text_cmd)
    sp = sub.add_parser("bingo-status", help="2nd-bingo confirmation (Jeff pt376u): is the 1st-bingo clip played or still waiting? (reads Supabase only)")
    sp.add_argument("--event-key", required=True, help="helper EventKey, e.g. clb-rehearsal-1 (rehearsal) or the night key")
    sp.add_argument("--for", dest="for_bingo", choices=["2nd", "3rd"], default="2nd",
                    help="which confirmation you are making: 2nd (default) or 3rd (combined 2nd+3rd / 1st+2nd+3rd, Jeff t377u)")
    sp.set_defaults(fn=cmd_bingo_status)
    sp = sub.add_parser("totals"); common(sp)
    sp.set_defaults(fn=lambda a: (totals(a.run, a.log, write=False), 0)[1])
    a = p.parse_args()
    return a.fn(a)


if __name__ == "__main__":
    raise SystemExit(main())
