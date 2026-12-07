#!/usr/bin/env python3
"""Night-of live board pipeline + wake-to-GitHub benchmark (spends NO ElevenLabs credits).

Two phases around the one TTS call that the agent makes through the ElevenLabs MCP:

  prepare  wake -> read the leaderboard (Supabase anon key, test=false) -> pick the
           Act middle per docs/run-of-show.md -> print the exact marked text, its billed
           length, and the exact MCP call to make.
  (agent)  creative_generate_speech(...) with generations_count 1, poll, download.
  publish  level the TTS mp3 (dry: highpass 70 + two-pass loudnorm -16 LUFS, TP -1.8,
           mono 44.1 kHz, 192k, matched to the pre-recorded lead-in) -> publish it with
           tools/publish_live_clip.py (slot, event key) -> poll GitHub until the clip and
           its manifest entry are visible -> print the benchmark totals.

Every phase appends timestamped lines to the benchmark log (default
docs/benchmarks/<run>.log): wake, board read, text ready, TTS requested, TTS returned,
mixed, push done, visible on GitHub (api), visible on GitHub (raw).

Examples (dry run 1):
  python3 tools/live_update.py prepare --run dryrun-1 --slot 03 --event-key clb-dryrun-1
  python3 tools/live_update.py mark    --run dryrun-1 --step "TTS requested"
  python3 tools/live_update.py publish --run dryrun-1 --slot 03 --event-key clb-dryrun-1 \
          --url '<master_url from creative_get_flow_run_status>'
  python3 tools/live_update.py publish ... --mp3 /path/to/tts.mp3        # if already downloaded
  python3 tools/live_update.py totals  --run dryrun-1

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

REPO = Path(__file__).resolve().parent.parent
WORK = Path(os.environ.get("DJ_LIVE_WORK", "/workspace/dj-santa-work/live"))
SUPABASE_URL = os.environ.get("SUPABASE_URL", "https://kyzbktbicjmxcgkcdrvh.supabase.co")
BOARD_CONFIG = Path(os.environ.get("BOARD_CONFIG_JS", "/workspace/christmas-bingo/board-config.js"))
DEFAULT_EVENT_NAME = "2026 Penoyer Family Christmas Lights"
GITHUB_REPO = "jtpenoyer/dj-santa"
BRANCH = "main"
VOICE_ID = "SA7eD52NRr8WAehitVt1"   # Tyler Cruz
MODEL_ID = "eleven_multilingual_v2"
EXCLUDED_CARD_IDS = {"B5SUM", "YJQUF"}
EXCLUDED_TEAMS = {"jeff test", "kat test"}
MAX_LIVE_CHARS = 220

# Pre-recorded lead-ins (plain text, for the 220-character rule) and outros, per docs/run-of-show.md.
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
    "A1-1": "Last I checked, {leader_team} leads with {leader_marked}. {open_spots} still up for grabs. I smell competition... smells like cookies.",
    "A1-2": "Last I checked, {leader_team} has {leader_marked}, and {runner_up} is {gap} back. {open_spots} still up for grabs. Drama!",
    "A1-3": "Last I checked, {leader_team} and {runner_up} are {gap} apart. {open_spots} still up for grabs. I LOVE it here.",
    "A1-4": "Last I checked, {leader_team} is way out front with {leader_marked}. {open_spots} still up for grabs. Pending North Pole review!",
    "A1-5": "Last I checked, {tied_teams} are tied at {tied_marked}. {open_spots} still open. Elf Code, rule nine: a tie is double the awesome.",
    "A1-6": "Last I checked, {close_team} is {needed_to_win} from bingo! {open_spots} still up for grabs. No celebrating YET!",
    "A1-7": "Big mover: {big_mover} just jumped {big_mover_gain} squares. That's not a comeback — that's a sequel.",
    "A2-1": "Last I checked, {leader_team} has {leader_marked}. {open_spots} still up for grabs. The mix is rising... and so is this race!",
    "A2-2": "Last I checked, {close_team} is {needed_to_win} from bingo! {open_spots} still up for grabs. Heat's going UP!",
    "A2-3": "Last I checked, {leader_team} is way out front with {leader_marked}. {open_spots} still up for grabs. Pending North Pole review — and the heat is ON!",
    "A3-1": "Last I checked, {leader_team} has {leader_marked}, and {runner_up} is {gap} back! {open_spots} still up for grabs! Roof's SHAKING!",
    "A3-2": "Last I checked, {close_team} is {needed_to_win} from bingo! {open_spots} still up for grabs! Cards up — do NOT blink!",
    "A3-3": "CODE RED! Last I checked, {close_team} needs just {needed_to_win}. {open_spots} still up for grabs! I can hear her boots!",
    "A3-4": "Last I checked, {leader_team} is way out front with {leader_marked}. {open_spots} still up for grabs. Pending North Pole review — and the workshop is ROARING!",
    "A3-5": "Last I checked, {tied_teams} are tied at {tied_marked}. {open_spots} still open. Elf Code, rule nine: a tie is double the awesome. Somebody BREAK this!",
    "A3-6": "Big mover: {big_mover} just jumped {big_mover_gain} squares! That's a LAUNCH — not a comeback!",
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
    last_visible = [m for m in marks if m["step"].startswith("visible on GitHub")]
    if last_visible:
        t = dt.datetime.fromisoformat(last_visible[0]["t"])
        out.append(f"  WAKE -> FIRST VISIBLE ON GITHUB: {(t - wake).total_seconds():.1f} s ({(t - wake).total_seconds() / 60:.2f} min)")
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
    text = T[tid].format(**v)
    # Optional big-mover add-on (needs the previous snapshot of this run/event).
    if prev:
        before = {r["card_id"]: int(r.get("marked") or 0) for r in prev.get("rows", [])}
        movers = sorted(((int(r.get("marked") or 0) - before.get(r["card_id"], 0), r["team"]) for r in live if r["card_id"] in before), reverse=True)
        if movers and movers[0][0] >= 3:
            add_id = "A1-7" if a < 3 else "A3-6"
            add = T[add_id].format(big_mover=movers[0][1], big_mover_gain=words(movers[0][0]))
            if len(text) + 1 + len(add) <= MAX_LIVE_CHARS - 12:
                text = f"{text} {add}"
                tid += "+" + add_id
    return tid, text, {"ranked": ranked, "open_spots": open_spots}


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
    outro = a.outro if a.outro is not None else OUTROS.get(a.slot, "Jingle UP!")
    text = f"{middle} {outro}".strip() if outro else middle
    lead = LEADINS.get(a.slot, "")
    dropped = ""
    if outro and (len(text) > MAX_LIVE_CHARS or (lead and len(lead) + 1 + len(text) > MAX_LIVE_CHARS)):
        text, dropped = middle, outro
    prev_path.parent.mkdir(parents=True, exist_ok=True)
    prev_path.write_text(json.dumps({"t": now().isoformat(), "rows": rows}, indent=2))
    st = load_state(a.run)
    st.update(slot=a.slot, event_key=a.event_key, template=tid, text=text, billed=len(text), leadin=lead)
    save_state(a.run, st)
    mark(a.run, "text ready", f"{tid}, {len(text)} billed chars{' (outro dropped: ' + dropped + ')' if dropped else ''}", a.log)
    print()
    print(f"Template: {tid}   open spots: {info['open_spots']}")
    print(f"Lead-in (pre-recorded, slot {a.slot}): {lead!r} ({len(lead)} chars)")
    print(f"LIVE TEXT ({len(text)} billed characters; lead-in + live = {len(lead) + 1 + len(text) if lead else len(text)}):")
    print(text)
    if len(text) < 150:
        print(f"(note: under the 150-220 target for the live piece; fine for the board as it stands)")
    print()
    out = WORK / a.run / f"{a.slot}-tts.mp3"
    print("NEXT: make exactly ONE ElevenLabs MCP call (CallDynamicTool), then mark 'TTS requested':")
    print(json.dumps(mcp_call(text), indent=2, ensure_ascii=False))
    print(f"Then poll creative_get_flow_run_status(flow_id, session_ids) until all_completed; take the media master_url")
    print(f"(or creative_get_generations full_res_url) and run:\n  python3 tools/live_update.py publish --run {a.run} --slot {a.slot} --event-key {a.event_key} --url '<url>'")
    print(f"(download target: {out})")
    return 0


def cmd_mark(a) -> int:
    mark(a.run, a.step, a.note or "", a.log)
    return 0


def cmd_publish(a) -> int:
    st = load_state(a.run)
    steps = [m["step"] for m in st.get("marks", [])]
    if "TTS returned" not in steps:
        mark(a.run, "TTS returned", a.tts_note or "TTS ready (marked by publish)", a.log)
    text = a.text or st.get("text", "")
    workdir = WORK / a.run
    workdir.mkdir(parents=True, exist_ok=True)
    raw = workdir / f"{a.slot}-tts.mp3"
    if a.url:
        req = urllib.request.Request(a.url, headers={"User-Agent": "dj-santa-live-update"})
        with urllib.request.urlopen(req, timeout=60) as r, raw.open("wb") as f:
            shutil.copyfileobj(r, f)
        mark(a.run, "TTS downloaded", f"{raw.stat().st_size} bytes", a.log)
    elif a.mp3:
        shutil.copyfile(a.mp3, raw)
    else:
        sys.exit("give --url or --mp3")
    leveled = workdir / f"{a.slot}-live-leveled.mp3"
    res = level(raw, leveled)
    lead = LEADIN_FILES.get(a.slot)
    match = ""
    if lead and lead.exists():
        li, lt = loudness(lead)
        match = f"; lead-in {li:.1f} LUFS / TP {lt:.1f} (delta {res['lufs'] - li:+.1f} LU)"
    if res["true_peak"] > -1.4:
        print(f"WARNING: true peak {res['true_peak']:.1f} dBTP is hotter than -1.5", file=sys.stderr)
    mark(a.run, "mixed", f"{res['duration']:.2f}s, {res['lufs']:.1f} LUFS, TP {res['true_peak']:.1f} dBTP, mono 44.1k 192k (input {res['input_lufs']:.1f}){match}", a.log)
    if a.no_publish:
        print(f"--no-publish: leveled file at {leveled}")
        totals(a.run, a.log)
        return 0
    cmd = [sys.executable, str(REPO / "tools" / "publish_live_clip.py"), str(leveled), "--slot", a.slot, "--event-key", a.event_key]
    if text:
        cmd += ["--text", text]
    r = subprocess.run(cmd, capture_output=True, text=True, cwd=str(REPO))
    print(r.stdout)
    if r.returncode != 0:
        print(r.stderr, file=sys.stderr)
        mark(a.run, "push FAILED", r.stderr.strip()[-300:], a.log)
        return 2
    m = re.search(r'"file":\s*"([^"]+)"', r.stdout)
    shm = re.search(r'"sha256":\s*"([0-9a-f]{64})"', r.stdout)
    rel = m.group(1) if m else ""
    sha = shm.group(1) if shm else None
    cm = re.search(r"Committed (\w+)", r.stdout)
    mark(a.run, "push done", f"{rel} commit {cm.group(1) if cm else '?'}", a.log)
    # Visible on GitHub: the API (what the helper reads first) and raw (its fallback).
    api_seen = raw_seen = False
    deadline = time.time() + a.verify_seconds
    while time.time() < deadline and not (api_seen and raw_seen):
        if not api_seen:
            man = gh_raw(f"repos/{GITHUB_REPO}/contents/manifest.json?ref={BRANCH}")
            meta = gh_json(f"repos/{GITHUB_REPO}/contents/{rel}?ref={BRANCH}")
            if man and rel in man and isinstance(meta, dict) and meta.get("path") == rel:
                api_seen = True
                mark(a.run, "visible on GitHub (api)", f"manifest lists {rel}; contents API size {meta.get('size')}", a.log)
        if not raw_seen and raw_ok(rel, sha):
            raw_seen = True
            mark(a.run, "visible on GitHub (raw)", f"raw.githubusercontent.com serves {rel} (sha256 ok)", a.log)
        if not (api_seen and raw_seen):
            time.sleep(3)
    if not api_seen:
        mark(a.run, "NOT visible via API", f"after {a.verify_seconds}s", a.log)
    totals(a.run, a.log)
    print("The helper (SyncIntervalSeconds 20) should log 'LIVE CLIP FIRST SEEN' within ~20 s of 'visible on GitHub (api)'.")
    return 0


def main() -> int:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd", required=True)
    def common(sp):
        sp.add_argument("--run", default="dryrun-1", help="benchmark run name (log docs/benchmarks/<run>.log)")
        sp.add_argument("--log", default=None, help="explicit benchmark log path")
    sp = sub.add_parser("prepare"); common(sp)
    sp.add_argument("--slot", default="03")
    sp.add_argument("--event-key", default="clb-dryrun-1")
    sp.add_argument("--event-name", default=DEFAULT_EVENT_NAME)
    sp.add_argument("--outro", default=None, help="override the slot outro ('' for none)")
    sp.add_argument("--wake-at", default=None, help="ISO time the agent woke (default: now)")
    sp.add_argument("--wake-note", default="")
    sp.add_argument("--fresh", action="store_true", help="restart this run's benchmark clock")
    sp.set_defaults(fn=cmd_prepare)
    sp = sub.add_parser("mark"); common(sp)
    sp.add_argument("--step", required=True); sp.add_argument("--note", default="")
    sp.set_defaults(fn=cmd_mark)
    sp = sub.add_parser("publish"); common(sp)
    sp.add_argument("--slot", default="03")
    sp.add_argument("--event-key", default="clb-dryrun-1")
    sp.add_argument("--url", default=None, help="TTS audio URL (master_url / full_res_url)")
    sp.add_argument("--mp3", default=None, help="TTS mp3 already on disk")
    sp.add_argument("--text", default=None)
    sp.add_argument("--tts-note", default="")
    sp.add_argument("--no-publish", action="store_true", help="level only; no git, no GitHub")
    sp.add_argument("--verify-seconds", type=int, default=240)
    sp.set_defaults(fn=cmd_publish)
    sp = sub.add_parser("totals"); common(sp)
    sp.set_defaults(fn=lambda a: (totals(a.run, a.log, write=False), 0)[1])
    a = p.parse_args()
    return a.fn(a)


if __name__ == "__main__":
    raise SystemExit(main())
