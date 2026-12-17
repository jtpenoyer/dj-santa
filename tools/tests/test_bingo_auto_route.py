"""Publish auto-route (Jeff t402u/t403u, Dec 16 2026 rehearsal): a 3rd bingo published as slot 'next' goes to slot 15 (game over)."""
import datetime as dt
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import live_update as L  # noqa: E402

EK = "clb-rehearsal-1"
UTC = dt.timezone.utc
A = "next-20261218T201000Z.mp3"
B = "next-20261218T202000Z.mp3"
C12 = "next-c12-next-20261218T201000Z--20261218T201300Z.mp3"
F = "15-20261218T203000Z.mp3"


def at(minute):
    return dt.datetime(2026, 12, 18, 20, minute, tzinfo=UTC).isoformat()


def clip(name, minute, slot="next"):
    return {"slot": slot, "event_key": EK, "url": f"https://example/live/{EK}/{name}", "created_at": at(minute)}


def played(name, minute, slot="next"):
    return {"kind": "clip_played", "at": at(minute), "detail": f"{name}; first seen 20:00:00.000", "slot": slot}


GL = [{"kind": "go_live", "at": at(0), "detail": "mode=live", "slot": ""}]


def route(clips, events, slot="next", sup=None, locked=None):
    return L.route_bingo_slot(EK, slot, sup, clips, GL + events, locked)


class AutoRoute(unittest.TestCase):
    def test_first_bingo_stays_next(self):
        slot, notes, ok = route([], [])
        self.assertEqual((slot, ok), ("next", True))

    def test_second_bingo_stays_next(self):
        slot, notes, ok = route([clip(A, 10)], [played(A, 11)])
        self.assertEqual((slot, ok), ("next", True))

    def test_third_bingo_routes_to_15(self):
        slot, notes, ok = route([clip(A, 10), clip(B, 20)], [played(A, 11), played(B, 21)])
        self.assertEqual((slot, ok), ("15", True))
        self.assertTrue(any("AUTO-ROUTE" in n and "SLOT 15" in n for n in notes))

    def test_third_after_combined_12_routes_to_15(self):
        slot, notes, ok = route([clip(A, 10), clip(C12, 13)], [played(C12, 14)])
        self.assertEqual((slot, ok), ("15", True))

    def test_third_with_locked_board_confirms(self):
        slot, _, ok = route([clip(A, 10), clip(B, 20)], [played(A, 11), played(B, 21)], locked=3)
        self.assertEqual((slot, ok), ("15", True))

    def test_third_by_count_but_board_disagrees_refuses(self):
        slot, notes, ok = route([clip(A, 10), clip(B, 20)], [played(A, 11), played(B, 21)], locked=2)
        self.assertFalse(ok)
        self.assertTrue(any("--no-auto-route" in n for n in notes))

    def test_second_still_waiting_refuses(self):
        slot, notes, ok = route([clip(A, 10), clip(B, 20)], [played(A, 11)])
        self.assertFalse(ok)
        self.assertTrue(any("combined 2nd+3rd" in n for n in notes))

    def test_final_already_waiting_refuses(self):
        slot, notes, ok = route([clip(A, 10), clip(B, 20), clip(F, 30, "15")], [played(A, 11), played(B, 21)])
        self.assertFalse(ok)

    def test_board_slot_and_slot_15_unchanged(self):
        self.assertEqual(route([], [], slot="13")[0], "13")
        self.assertEqual(route([clip(A, 10), clip(B, 20)], [played(A, 11), played(B, 21)], slot="15")[0], "15")

    def test_combined_clip_unchanged(self):
        slot, _, ok = route([clip(A, 10), clip(B, 20)], [played(A, 11)], sup=B)
        self.assertEqual((slot, ok), ("next", True))

    def test_locked_three_but_only_second_warns(self):
        slot, notes, ok = route([clip(A, 10)], [played(A, 11)], locked=3)
        self.assertEqual((slot, ok), ("next", True))
        self.assertTrue(any("WARNING" in n for n in notes))


class PublishHook(unittest.TestCase):
    """cmd_publish's auto_route_publish with Supabase faked (no network, no rows written)."""

    def setUp(self):
        self._lc, self._he = L.dj_supabase.live_clips, L.dj_supabase.helper_events

    def tearDown(self):
        L.dj_supabase.live_clips, L.dj_supabase.helper_events = self._lc, self._he

    def args(self, **kw):
        import argparse
        d = dict(slot="next", event_key=EK, combined_supersedes=None, no_auto_route=False, event_name=None)
        d.update(kw)
        return argparse.Namespace(**d)

    def test_rehearsal_mis_slot_is_routed(self):
        # Dec 16 rehearsal: 1st and 2nd bingo played from slot next; the 3rd was published to slot next too.
        L.dj_supabase.live_clips = lambda ek, limit=60: [clip(A, 10), clip(B, 20)]
        L.dj_supabase.helper_events = lambda ek, kinds=None, limit=5000: GL + [played(A, 11), played(B, 21)]
        a = self.args()
        L.auto_route_publish(a)
        self.assertEqual(a.slot, "15")

    def test_no_auto_route_keeps_next(self):
        L.dj_supabase.live_clips = lambda ek, limit=60: [clip(A, 10), clip(B, 20)]
        L.dj_supabase.helper_events = lambda ek, kinds=None, limit=5000: GL + [played(A, 11), played(B, 21)]
        a = self.args(no_auto_route=True)
        L.auto_route_publish(a)
        self.assertEqual(a.slot, "next")

    def test_supabase_down_keeps_next(self):
        def boom(*a, **k):
            raise OSError("offline")
        L.dj_supabase.live_clips = boom
        a = self.args()
        L.auto_route_publish(a)
        self.assertEqual(a.slot, "next")

    def test_refusal_exits_7(self):
        L.dj_supabase.live_clips = lambda ek, limit=60: [clip(A, 10), clip(B, 20)]
        L.dj_supabase.helper_events = lambda ek, kinds=None, limit=5000: GL + [played(A, 11)]
        with self.assertRaises(SystemExit) as cm:
            L.auto_route_publish(self.args())
        self.assertEqual(cm.exception.code, 7)


if __name__ == "__main__":
    unittest.main()
