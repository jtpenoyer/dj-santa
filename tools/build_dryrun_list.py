#!/usr/bin/env python3
"""Build helper/run-of-show.dryrun.json from the night list (helper/run-of-show.json).

Jeff t246u: the dry run should rehearse the full show as far as clips are recorded.
Rule:
  - Walk the night list items in order. Keep each item whose own clip file exists
    (canned: "file"; live: "leadin"). A canned "fallback" stand-in does NOT count.
  - Stop at the FIRST item whose clip is missing. That item and everything after it
    are left out, so the dry run never plays a placeholder or skips over a gap.
  - Keep every stinger whose file exists and whose break comes before the break of
    the first missing item (all recorded stingers up to the stop point). Missing stinger
    placeholders (S-BS, S-JB...) are skipped, never a stop (Jeff pt277u).
  - The SN item (kind 'sn') counts as recorded when both sn_a and sn_b exist.
  - stop_after_last_item: the helper stops once every item AND every listed stinger has
    played or been passed (a stinger due after the last spot still fires).
  - Items are copied verbatim from the night list, so live boards keep their
    leadin/bed keys and pinned breaks; each live board gets standin = clips/dryrun/live-update-inserted-here.mp3, missing = standin.
  - Overtime items (OT1-OT4) are left out even when recorded (Dec 15 decision, option 1):
    the dry run ends right after S-JB with "Run of show complete". Overtime spots only
    make sense while the final segment loops, and OT2-OT4 cannot fire once the playlist
    passes slot 35, so a dry run that included them would not stop. Opt-in:
    "DryRunIncludeOvertime": true in helper/config.dryrun.json includes them.
The EventKey lives in helper/config.dryrun.json (clb-dryrun-*), not in this file.

Usage:
  python3 tools/build_dryrun_list.py            # write helper/run-of-show.dryrun.json
  python3 tools/build_dryrun_list.py --check    # exit 1 if the file is out of date
"""
import json, os, sys

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
NIGHT = os.path.join(REPO, 'helper', 'run-of-show.json')
OUT = os.path.join(REPO, 'helper', 'run-of-show.dryrun.json')
CFG = os.path.join(REPO, 'helper', 'config.dryrun.json')
DUR = os.path.join(REPO, 'helper', 'track-durations.json')
GENERIC_DRYRUN = 'clips/dryrun/live-update-inserted-here.mp3'  # espeak-ng "Live update inserted here." (Jeff t342u)


def exists(rel):
    return bool(rel) and os.path.isfile(os.path.join(REPO, rel))


def item_clip(it):
    if it.get('kind') == 'sn':
        return it.get('sn_b')
    return it.get('leadin') if it.get('kind') == 'live' else it.get('file')


def item_ready(it):
    """An item's own clip(s) exist. The SN item needs both SN-A and SN-B."""
    if it.get('kind') == 'sn':
        return exists(it.get('sn_a')) and exists(it.get('sn_b'))
    return exists(item_clip(it))


def norm(s):
    return (s or '').lower().replace('é', 'e').replace("'", '')


def slot_of(tracks, song):
    """Loose title+artist slot lookup (1-based), like the helper's title AND artist match."""
    t, a = norm(song.get('title')), norm(song.get('artist'))
    hits = [i + 1 for i, tr in enumerate(tracks)
            if t and (t in norm(tr.get('title')) or norm(tr.get('title')) in t)
            and a and (a in norm(tr.get('artist')) or norm(tr.get('artist')) in a)]
    return hits[0] if len(hits) == 1 else None


def item_slot(tracks, it):
    if it.get('song'):
        return slot_of(tracks, it['song'])
    if it.get('trigger'):
        return slot_of(tracks, it['trigger'])
    br = it.get('breaks') or []
    slots = [slot_of(tracks, b['from']) for b in br]
    slots = [s for s in slots if s]
    return min(slots) if slots else None


def include_overtime():
    try:
        return json.load(open(CFG, encoding='utf-8-sig')).get('DryRunIncludeOvertime') is True
    except (OSError, ValueError):
        return False


def is_overtime(it):
    return str(it.get('id', '')).startswith('OT') or it.get('type') == 'overtime'


def build():
    night = json.load(open(NIGHT, encoding='utf-8'))
    tracks = json.load(open(DUR, encoding='utf-8'))['tracks']
    items, stopped_at = [], None
    keep_ot = include_overtime()
    night_items = [it for it in night['items'] if keep_ot or not is_overtime(it)]
    dropped_ot = [it['id'] for it in night['items'] if not keep_ot and is_overtime(it)]
    for it in night_items:
        if item_ready(it):
            it = dict(it)
            # Jeff t342u: every live board in the DRY-RUN list uses the one generic clip when no live clip arrives.
            if it.get('kind') == 'live':
                it['standin'] = GENERIC_DRYRUN
                it['missing'] = 'standin'
            items.append(it)
        else:
            stopped_at = it
            break
    stop_slot = item_slot(tracks, stopped_at) if stopped_at else None
    # Stingers never stop the walk (Jeff pt277u): a recorded stinger before the stop point is kept, a missing
    # stinger placeholder (e.g. S-BS) is skipped and listed. Only a missing spot/board/SN item stops the list.
    stingers, skipped_stingers = [], []
    for st in night.get('stingers', []):
        s = slot_of(tracks, st['break']['from'])
        before_stop = stop_slot is None or (s is not None and s < stop_slot)
        if before_stop and exists(st.get('file')):
            stingers.append(st)
        elif before_stop:
            skipped_stingers.append(st['id'])
    ids = ', '.join(i['id'] for i in items)
    sids = ', '.join(s['id'] for s in stingers)
    ot_txt = (f"Overtime items left out even if recorded (the dry run ends after S-JB): {', '.join(dropped_ot)}."
               if dropped_ot else '')
    stop_txt = (f"Stops before spot {stopped_at['id']} (its clip {item_clip(stopped_at) or '(no lead-in)'} is not recorded)."
                if stopped_at else ("Covers every night-list item except overtime." if dropped_ot else "Covers every night-list item."))
    out = {
        '_comment': ("DRY RUN list, GENERATED by tools/build_dryrun_list.py from helper/run-of-show.json (Jeff t246u). "
                     "Do not hand-edit: re-run the script after recording new clips. Items in night order through the last "
                     f"recorded clip, stopping at the first missing clip. {stop_txt} Items: {ids}. Stingers: {sids}. "
                     + ot_txt + (' ' if ot_txt else '')
                     + (f"Stingers before the stop with no file (left out): {', '.join(skipped_stingers)}. " if skipped_stingers else '')
                     + "Used only by config.dryrun.json / Start-DryRun.bat (EventKey clb-dryrun-*), so nothing here can play on Dec 18. "
                     "Live boards use the generic dry-run stand-in clips/dryrun/live-update-inserted-here.mp3 when no live clip arrives (Jeff t342u; the night list has no stand-ins). After the last item the autopilot stops; the music keeps playing."),
        'name': f"Dry run: full show through the last recorded clip ({ids.split(', ')[-1] if ids else 'none'})",
        'stop_after_last_item': True,
        'items': items,
    }
    for k in ('finale', 'bingo_tails', 'bingo_break_in', 'skip_jumps', 'awards', 'spares', 'missed_update_standins', '_missed_update_note'):
        if k in night:
            out[k] = night[k]
    out['stingers'] = stingers
    return out, items, stingers, stopped_at


def main():
    out, items, stingers, stopped_at = build()
    text = json.dumps(out, ensure_ascii=False, indent=2) + '\n'
    if '--check' in sys.argv:
        cur = open(OUT, encoding='utf-8').read() if os.path.exists(OUT) else ''
        same = cur == text
        print('dry-run list is up to date' if same else 'dry-run list is OUT OF DATE: run python3 tools/build_dryrun_list.py')
        sys.exit(0 if same else 1)
    if os.path.exists(OUT):
        with open(OUT + '.prev', 'w', encoding='utf-8') as f:
            f.write(open(OUT, encoding='utf-8').read())
    with open(OUT, 'w', encoding='utf-8') as f:
        f.write(text)
    print('items:   ', ', '.join(i['id'] for i in items))
    print('stingers:', ', '.join(s['id'] for s in stingers))
    print('stops before:', stopped_at['id'] if stopped_at else '(end of list)')
    print('wrote', os.path.relpath(OUT, REPO), '(previous copy kept as run-of-show.dryrun.json.prev, not committed)')


if __name__ == '__main__':
    main()
