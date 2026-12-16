"""Dec 16 2026 (Jeff): raise the live-line character limit (was 220; add-on check 208) so the big-mover add-on
(A1-7 / A3-6) fits the longest A1/A2/A3 line with realistic long team names. No template wording or tags changed."""
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import live_update as L  # noqa: E402

LONG = ["The Penoyer Express", "Rockin' in a Winchell WONDERland", "Hopkin' around the Christmas Tree"]
TYPICAL = ["The Penoyers", "Team Jingle Jammers", "Team Sleigh Bells"]


def card(team, cid, needed, marked, locked=False):
    return {"team": team, "card_id": cid, "needed": needed, "marked": marked, "locked": locked}


def boards():
    out = []
    for ln in (1, 2, 3, 5, 8):
        for gap in (0, 1, 2, 3, 5):
            for locked in (0, 1, 2):
                rows = [card("Z%d" % k, "L%d" % k, 0, 24, True) for k in range(locked)]
                rows += [card("A", "1", ln, 23), card("B", "2", ln + gap, 23 if gap == 0 else 10),
                         card("C", "3", ln + gap + 2, 6)]
                out.append(rows)
    return out


SLOTS = {"03": 1, "05": 1, "07": 2, "09": 2, "11": 3, "13": 3, "14": 3, "OT2": 3, "OT4": 3}


class BigMoverFitsTests(unittest.TestCase):
    def test_limit_is_394(self):
        self.assertEqual(L.MAX_LIVE_CHARS, 394)

    def test_big_mover_added_on_every_template_with_long_names(self):
        missing = []
        for names in (TYPICAL, LONG):
            for st in boards():
                for perm in {tuple(names), tuple(reversed(names)), (names[1], names[2], names[0])}:
                    rows = [dict(r) for r in st]
                    un = [r for r in rows if not r["locked"]]
                    for r, n in zip(un, perm):
                        r["team"] = n
                    for mv in un:
                        prev = {"rows": [dict(r, marked=max(0, int(r["marked"]) - (23 if r["card_id"] == mv["card_id"] else 0)))
                                         for r in rows]}
                        for slot in SLOTS:
                            tid, text, _ = L.pick_middle(rows, slot, prev)
                            if "+" not in tid:
                                missing.append((slot, tid, text))
                            else:
                                self.assertIn("Big mover:", text)
                                self.assertIn('"', text)
        self.assertEqual(missing, [], missing[:3])

    def test_longest_line_plus_addon_is_within_addon_budget(self):
        # A3-5 tie with the two longest test names, twenty-three squares, plus the longest A3-6 add-on = 382.
        main = L.T["A3-5"].format(tied_teams='"Hopkin\' around the Christmas Tree" and "Rockin\' in a Winchell WONDERland"',
                                  tied_marked="twenty-three squares", open_spots="Second and third")
        add = L.T["A3-6"].format(big_mover=L.quote_team("Hopkin' around the Christmas Tree"), big_mover_gain="twenty-three")
        self.assertEqual(len(main), 249)
        self.assertEqual(len(add), 132)
        self.assertLessEqual(len(main) + 1 + len(add), L.MAX_LIVE_CHARS - 12)
        self.assertLessEqual(len(main) + 1 + len(add) + len(" Jingle UP!"), L.MAX_LIVE_CHARS)

    def test_a3_5_keeps_its_outro_with_long_names(self):
        main = L.T["A3-5"].format(tied_teams='"Hopkin\' around the Christmas Tree" and "Rockin\' in a Winchell WONDERland"',
                                  tied_marked="twenty-three squares", open_spots="All three spots")
        self.assertLessEqual(len(main + " Jingle UP!"), L.MAX_LIVE_CHARS)

    def test_template_wording_unchanged(self):
        self.assertEqual(L.T["A1-7"], "Big mover: {big_mover} just jumped {big_mover_gain} squares. That's not a comeback... [excited] that's a sequel.")
        self.assertEqual(L.T["A3-6"], "Big mover: {big_mover} just jumped {big_mover_gain} squares! That's not a comeback... [excited] that's a LAUNCH!")
        self.assertTrue(L.T["A3-5"].endswith("now somebody BREAK it!"))


if __name__ == "__main__":
    unittest.main()
