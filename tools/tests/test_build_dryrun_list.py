"""Unit tests for tools/build_dryrun_list.py (Jeff pt277u): missing stinger placeholders are skipped (never a stop),
the walk stops at the first missing spot/board, and the SN item counts as recorded only when SN-A and SN-B exist."""
import json
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import build_dryrun_list as B  # noqa: E402

TRACKS = [{"title": f"Song {i}", "artist": f"Artist {i}"} for i in range(1, 11)]


def song(i):
    return {"title": f"Song {i}", "artist": f"Artist {i}"}


def brk(i):
    return [{"from": song(i), "to": song(i + 1)}]


class BuildDryRunListTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        (self.root / 'helper').mkdir()
        (self.root / 'clips').mkdir()
        self._saved = (B.REPO, B.NIGHT, B.DUR)
        B.REPO = str(self.root)
        B.NIGHT = str(self.root / 'helper' / 'run-of-show.json')
        B.DUR = str(self.root / 'helper' / 'track-durations.json')
        (self.root / 'helper' / 'track-durations.json').write_text(json.dumps({"tracks": TRACKS}))

    def tearDown(self):
        B.REPO, B.NIGHT, B.DUR = self._saved
        self.tmp.cleanup()

    def clip(self, name):
        (self.root / 'clips' / name).write_bytes(b'x')
        return f'clips/{name}'

    def night(self, items, stingers):
        (self.root / 'helper' / 'run-of-show.json').write_text(json.dumps({"items": items, "stingers": stingers}))
        out, items, stingers, stopped = B.build()
        return [i['id'] for i in items], [s['id'] for s in stingers], (stopped or {}).get('id'), out

    def test_missing_stinger_is_skipped_not_a_stop(self):
        items = [{"id": "01", "file": self.clip('01.mp3'), "breaks": brk(1)},
                 {"id": "02", "file": self.clip('02.mp3'), "breaks": brk(5)}]
        stingers = [{"id": "S-OK", "file": self.clip('s-ok.mp3'), "break": brk(2)[0]},
                    {"id": "S-BS", "file": "clips/missing.mp3", "break": brk(3)[0]},
                    {"id": "S-LATE", "file": self.clip('s-late.mp3'), "break": brk(7)[0]}]
        ids, sids, stopped, out = self.night(items, stingers)
        self.assertEqual(ids, ['01', '02'])
        self.assertEqual(sids, ['S-OK', 'S-LATE'])  # no stop point: every recorded stinger is kept
        self.assertIsNone(stopped)
        self.assertIn('S-BS', out['_comment'])

    def test_missing_spot_stops_the_list(self):
        items = [{"id": "01", "file": self.clip('01.mp3'), "breaks": brk(1)},
                 {"id": "02", "kind": "live", "leadin": "clips/nope.mp3", "breaks": brk(4)},
                 {"id": "03", "file": self.clip('03.mp3'), "breaks": brk(6)}]
        stingers = [{"id": "S-A", "file": self.clip('a.mp3'), "break": brk(2)[0]},
                    {"id": "S-B", "file": self.clip('b.mp3'), "break": brk(5)[0]}]
        ids, sids, stopped, _ = self.night(items, stingers)
        self.assertEqual(ids, ['01'])
        self.assertEqual(stopped, '02')
        self.assertEqual(sids, ['S-A'])  # S-B is after the stop point

    def test_sn_item_needs_both_files(self):
        a = self.clip('sn-a.mp3')
        items = [{"id": "01", "file": self.clip('01.mp3'), "breaks": brk(1)},
                 {"id": "SN", "kind": "sn", "song": song(3), "sn_a": a, "sn_b": "clips/sn-b.mp3"},
                 {"id": "09", "file": self.clip('09.mp3'), "breaks": brk(5)}]
        ids, _, stopped, _ = self.night(items, [])
        self.assertEqual((ids, stopped), (['01'], 'SN'))
        self.clip('sn-b.mp3')
        ids, _, stopped, _ = self.night(items, [])
        self.assertEqual((ids, stopped), (['01', 'SN', '09'], None))


if __name__ == '__main__':
    unittest.main()
