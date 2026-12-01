#!/usr/bin/env python3
"""Read-only snapshot of Christmas Lights Bingo standings.

Uses only SUPABASE_URL + SUPABASE_ANON_KEY (the public anon key). Never the
service role key. This script does not write to the database.

Filters match the helper/DJ rules:
  - drop rows where test is true
  - drop developer stubs B5SUM ("Jeff Test") and YJQUF ("Kat Test")
  - also drop those stub team names even if the card_id has changed

Prints remaining rows and a suggested "last I checked..." script. Does not
declare a winner; final results stay "pending North Pole review."
"""
from __future__ import annotations

import json
import os
import sys
import urllib.error
import urllib.parse
import urllib.request

EXCLUDED_CARD_IDS = frozenset({"B5SUM", "YJQUF"})
EXCLUDED_TEAM_NAMES = frozenset({"jeff test", "kat test"})
COLUMNS = ["team", "goal", "marked", "needed", "locked", "test", "event_key", "card_id"]


def fail(message: str, code: int = 1) -> None:
    print(message, file=sys.stderr)
    raise SystemExit(code)


def fetch_reports(url: str, anon_key: str) -> list[dict]:
    base = url.rstrip("/")
    query = urllib.parse.urlencode({"select": ",".join(COLUMNS)})
    endpoint = f"{base}/rest/v1/reports?{query}"
    req = urllib.request.Request(
        endpoint,
        headers={
            "apikey": anon_key,
            "Authorization": f"Bearer {anon_key}",
            "Accept": "application/json",
        },
        method="GET",
    )
    try:
        with urllib.request.urlopen(req, timeout=20) as resp:
            return json.loads(resp.read().decode("utf-8"))
    except urllib.error.HTTPError as exc:
        fail(f"Supabase HTTP {exc.code}: {exc.reason}")
    except urllib.error.URLError as exc:
        fail(f"Could not reach Supabase: {exc.reason}")
    return []


def is_stub(row: dict) -> bool:
    card = str(row.get("card_id") or "").strip().upper()
    team = str(row.get("team") or "").strip().lower()
    return card in EXCLUDED_CARD_IDS or team in EXCLUDED_TEAM_NAMES


def is_test(row: dict) -> bool:
    value = row.get("test")
    return value is True or value == "true" or value == "t" or value == 1


def suggest_script(rows: list[dict]) -> tuple[str, bool]:
    """Return (script, is_example)."""
    if not rows:
        return (
            "Last I checked, the Jingle Belters had five squares marked, "
            "and the Candy Cane Crew were right behind with four. Nobody is "
            "locked in, and the final results are pending North Pole review. "
            "Keep those pencils moving!",
            True,
        )

    # Rank by marked desc, needed asc, without calling anyone the winner.
    ranked = sorted(
        rows,
        key=lambda r: (-_as_int(r.get("marked")), _as_int(r.get("needed")), str(r.get("team") or "")),
    )
    top = ranked[0]
    parts = [
        "Last I checked, "
        f"{top.get('team')} had {_as_int(top.get('marked'))} squares marked"
    ]
    if len(ranked) >= 2:
        second = ranked[1]
        parts.append(
            f", and {second.get('team')} were close behind with {_as_int(second.get('marked'))}"
        )
    locked = [r.get("team") for r in ranked if r.get("locked") is True]
    if locked:
        parts.append(". A card or two looks locked, but nothing is official yet")
    else:
        parts.append(". Nobody is locked in")
    parts.append(
        ", and the final results are pending North Pole review. Keep those pencils moving!"
    )
    return ("".join(parts), False)


def _as_int(value) -> int:
    try:
        return int(value)
    except (TypeError, ValueError):
        return 0


def main() -> int:
    url = os.environ.get("SUPABASE_URL", "").strip()
    key = os.environ.get("SUPABASE_ANON_KEY", "").strip()
    if not url or not key:
        fail(
            "Set SUPABASE_URL and SUPABASE_ANON_KEY in the environment. "
            "Use the public anon key only — never the service role key."
        )

    rows = fetch_reports(url, key)
    excluded_test = [r for r in rows if is_test(r)]
    excluded_stub = [r for r in rows if (not is_test(r)) and is_stub(r)]
    remaining = [r for r in rows if (not is_test(r)) and (not is_stub(r))]

    print(f"Fetched {len(rows)} row(s) from public.reports")
    print(f"Excluded test=true: {len(excluded_test)}")
    print(f"Excluded developer stubs (Jeff Test / Kat Test / B5SUM / YJQUF): {len(excluded_stub)}")
    for row in excluded_stub:
        print(f"  stub: team={row.get('team')} card_id={row.get('card_id')} event_key={row.get('event_key')}")
    print(f"Remaining after filters: {len(remaining)}")
    if remaining:
        print(json.dumps(remaining, indent=2))
        testish = [r for r in remaining if "test" in str(r.get("team") or "").lower()]
        if testish:
            print(
                "NOTE: Some remaining team names still look like fixtures "
                f"({', '.join(r.get('team') or '?' for r in testish)}). "
                "Consider using the example script until real event teams appear.",
                file=sys.stderr,
            )
    else:
        print("No real standings rows. Use the example script and mark the clip example=true.")

    script, is_example = suggest_script(remaining)
    print()
    print("Suggested script ({0}):".format("EXAMPLE" if is_example else "live, still unofficial"))
    print(script)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
