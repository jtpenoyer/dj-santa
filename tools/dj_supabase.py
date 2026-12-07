"""Tiny Supabase REST client for the DJ Santa box tools (anon key only).

The anon key is the public one the leaderboard site already ships. Never put a
service-role key here or anywhere in this repo. Key lookup order:
  1. env DJ_SUPABASE_ANON_KEY (and DJ_SUPABASE_URL)
  2. helper/config.json SupabaseAnonKey / SupabaseUrl
Tables: dj_live_clips (live-clip manifest), dj_helper_events (helper telemetry).
"""
from __future__ import annotations

import base64
import json
import os
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent


def load_conf() -> tuple[str, str]:
    url = os.environ.get("DJ_SUPABASE_URL", "")
    key = os.environ.get("DJ_SUPABASE_ANON_KEY", "")
    if not (url and key):
        for name in ("config.json", "config.dryrun.json"):
            p = REPO / "helper" / name
            if p.exists():
                c = json.loads(p.read_text(encoding="utf-8-sig"))
                url = url or c.get("SupabaseUrl", "")
                key = key or c.get("SupabaseAnonKey", "")
            if url and key:
                break
    if not (url and key):
        raise SystemExit("No Supabase URL/anon key (set DJ_SUPABASE_ANON_KEY or helper/config.json SupabaseAnonKey).")
    try:
        role = json.loads(base64.urlsafe_b64decode(key.split(".")[1] + "==")).get("role")
    except Exception:
        role = None
    if role != "anon":
        raise SystemExit(f"Refusing to use a Supabase key whose role is {role!r}; only the public anon key is allowed.")
    return url.rstrip("/"), key


def request(method: str, path: str, body=None, timeout: float = 10.0, prefer: str = "") -> tuple[int, object]:
    url, key = load_conf()
    headers = {"apikey": key, "Authorization": "Bearer " + key, "Accept": "application/json"}
    data = None
    if body is not None:
        data = json.dumps(body).encode()
        headers["Content-Type"] = "application/json"
    if prefer:
        headers["Prefer"] = prefer
    req = urllib.request.Request(url + "/rest/v1/" + path, data=data, headers=headers, method=method)
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            raw = r.read().decode() or "null"
            return r.status, json.loads(raw)
    except urllib.error.HTTPError as e:
        try:
            detail = json.loads(e.read().decode() or "null")
        except Exception:
            detail = None
        return e.code, detail


def insert_live_clip(event_key: str, slot: str, url: str, sha256: str, size_bytes: int | None, duration_s: float | None) -> dict:
    row = {"event_key": event_key, "slot": slot, "url": url, "sha256": sha256,
           "size_bytes": size_bytes, "duration_s": None if duration_s is None else round(float(duration_s), 3)}
    code, out = request("POST", "dj_live_clips", row, prefer="return=representation")
    if code != 201 or not out:
        raise RuntimeError(f"Supabase insert failed: HTTP {code} {out}")
    return out[0]


def live_clips(event_key: str, limit: int = 50) -> list[dict]:
    q = urllib.parse.urlencode({"event_key": f"eq.{event_key}", "select": "*", "order": "created_at.desc", "limit": str(limit)})
    code, out = request("GET", "dj_live_clips?" + q)
    if code != 200:
        raise RuntimeError(f"Supabase select failed: HTTP {code} {out}")
    return list(out or [])


def helper_events(event_key: str, since_iso: str = "", kinds: list[str] | None = None, limit: int = 1000) -> list[dict]:
    params = [("event_key", f"eq.{event_key}"), ("select", "*"), ("order", "at.asc"), ("limit", str(limit))]
    if since_iso:
        params.append(("at", f"gte.{since_iso}"))
    if kinds:
        params.append(("kind", "in.(" + ",".join(kinds) + ")"))
    code, out = request("GET", "dj_helper_events?" + urllib.parse.urlencode(params))
    if code != 200:
        raise RuntimeError(f"Supabase select failed: HTTP {code} {out}")
    return list(out or [])
