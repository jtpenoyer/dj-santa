"""Unit tests: approved Act 2 live middles (Jeff t349u) with baked-in openers, opener freshness across consecutive
updates (A1 -> A2 -> A2 -> A3 -> A3, approved A3 lines Jeff t359u-t364u), and quoted team names (Jeff t347u)."""
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import live_update as L  # noqa: E402

T1, T2, T3 = "The Penoyer Express", "Rockin' in a Winchell WONDERland", "Hopkin' around the Christmas Tree"


def card(team, needed, marked):
    return {"card_id": team, "team": team, "needed": needed, "marked": marked, "locked": False}


A3_BOARDS = {
    "A3-1": [card(T1, 6, 18), card(T2, 8, 16), card(T3, 12, 12)],
    "A3-2": [card(T1, 2, 22), card(T2, 5, 19), card(T3, 12, 12)],
    "A3-3": [card(T1, 1, 23), card(T2, 5, 19), card(T3, 12, 12)],
    "A3-4": [card(T1, 5, 19), card(T2, 9, 15), card(T3, 12, 12)],
    "A3-5": [card(T1, 6, 18), card(T2, 6, 18), card(T3, 12, 12)],
}


BOARDS = {
    "A2-1": [card(T1, 6, 18), card(T2, 8, 16), card(T3, 12, 12)],
    "A2-2": [card(T1, 2, 22), card(T2, 5, 19), card(T3, 12, 12)],
    "A2-3": [card(T1, 5, 19), card(T2, 9, 15), card(T3, 12, 12)],
}


def render(slot, board, prev_text):
    tid, text, _ = L.pick_middle(BOARDS[board], slot, None)
    text, note = L.choose_opener_variant(tid, text, prev_text)
    return tid, text, note


class A2Templates(unittest.TestCase):
    def test_selection(self):
        for slot in ("07", "09"):
            for want, rows in BOARDS.items():
                self.assertEqual(L.pick_middle(rows, slot, None)[0], want)

    def test_quoted_names(self):
        for want, rows in BOARDS.items():
            text = L.pick_middle(rows, "07", None)[0] and L.pick_middle(rows, "07", None)[1]
            self.assertIn('"', text)
            for n in (T1, T2, T3):
                if n in text:
                    self.assertIn(f'"{n}"', text)

    def test_same_a2_twice_rotates(self):
        for b in BOARDS:
            tid, first, _ = render("07", b, None)
            self.assertEqual(tid, b)
            tid2, second, note = render("09", b, first)
            self.assertIn("opener rotated", note, (b, first, second))
            self.assertNotEqual(L.opener_of(first), L.opener_of(second), (first, second))
            self.assertIn("Last I checked,", second)

    def test_chain_never_repeats_back_to_back(self):
        a1_boards = [[card(T1, 8, 16), card(T2, 11, 13), card(T3, 14, 10)], BOARDS["A2-2"], BOARDS["A2-1"]]
        for a1 in a1_boards:
            _, t1, _ = L.pick_middle(a1, "05", None), None, None
            tid1, t1, _ = L.pick_middle(a1, "05", None)
            t1, _ = L.choose_opener_variant(tid1, t1, None)
            for b7 in BOARDS:
                _, t7, _ = render("07", b7, t1)
                self.assertNotEqual(L.opener_of(t1), L.opener_of(t7), (t1, t7))
                for b9 in BOARDS:
                    _, t9, _ = render("09", b9, t7)
                    self.assertNotEqual(L.opener_of(t7), L.opener_of(t9), (t7, t9))
                    # Jeff t359u-t364u: A3 lines carry their own openers; rotation applies across A2 -> A3 too.
                    for a3 in A3_BOARDS:
                        tid11, t11, _ = L.pick_middle(A3_BOARDS[a3], "11", None)
                        t11, _ = L.choose_opener_variant(tid11, t11, t9)
                        self.assertEqual(tid11, a3)
                        self.assertTrue(L.opener_of(t11), t11)
                        self.assertNotEqual(L.opener_of(t9), L.opener_of(t11), (t9, t11))
                        for a3b in A3_BOARDS:
                            tid13, t13, _ = L.pick_middle(A3_BOARDS[a3b], "13", None)
                            t13, _ = L.choose_opener_variant(tid13, t13, t11)
                            self.assertNotEqual(L.opener_of(t11), L.opener_of(t13), (t11, t13))

    def test_alternates_use_only_jeff_openers(self):
        for b in BOARDS:
            for alt in L.OPENER_VARIANTS[b]:
                self.assertIn(L.opener_of(alt), L.OPENERS, alt)
            self.assertEqual(L.OPENER_VARIANTS[b][0], L.T[b][:len(L.OPENER_VARIANTS[b][0])])


if __name__ == "__main__":
    unittest.main()
