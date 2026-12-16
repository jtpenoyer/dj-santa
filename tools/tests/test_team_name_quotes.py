"""Unit tests: every team name sent to ElevenLabs is wrapped in double quotes (standing rule, Jeff t347u,
Dec 15 2026). Covers the live-middle templates (incl. tied teams and the big-mover add-on), opener rotation of an
already-quoted text, and the bingo 1st/2nd/3rd live texts. No network."""
import contextlib
import io
import re
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import live_update as L  # noqa: E402

T1, T2, T3 = "The Penoyer Express", "Rockin' in a Winchell WONDERland", "Hopkin' around the Christmas Tree"


def card(team, needed, marked):
    return {"card_id": team, "team": team, "needed": needed, "marked": marked, "locked": False}


class QuoteTeam(unittest.TestCase):
    def test_wraps(self):
        self.assertEqual(L.quote_team(T1), f'"{T1}"')

    def test_no_double_quoting(self):
        for q in (f'"{T1}"', f"\u201c{T1}\u201d"):
            self.assertEqual(L.quote_team(q), q)

    def test_tied_each_name(self):
        v = L.quote_team_values({"tied_teams": f"{T1} and {T2}"})
        self.assertEqual(v["tied_teams"], f'"{T1}" and "{T2}"')
        v = L.quote_team_values({"tied_teams": f'"{T1}" and {T2}'})
        self.assertEqual(v["tied_teams"], f'"{T1}" and "{T2}"')

    def test_non_team_values_untouched(self):
        v = L.quote_team_values({"leader_marked": "ten squares", "open_spots": "All three spots"})
        self.assertEqual(v, {"leader_marked": "ten squares", "open_spots": "All three spots"})


class Middles(unittest.TestCase):
    def assertQuoted(self, text, names):
        for n in names:
            if n not in text:
                continue
            self.assertIn(f'"{n}"', text, text)
            bare = re.sub(r'"[^"]*"', "", text)
            self.assertNotIn(n, bare, f"unquoted {n!r} in {text!r}")
            self.assertNotIn(f'""{n}""', text, text)

    def test_every_template_quotes_names(self):
        boards = {
            "lead": [card(T1, 8, 16), card(T2, 11, 13), card(T3, 14, 10)],
            "close_gap1": [card(T1, 5, 19), card(T2, 6, 18), card(T3, 14, 10)],
            "far": [card(T1, 4, 20), card(T2, 9, 15), card(T3, 14, 10)],
            "tie": [card(T1, 6, 18), card(T2, 6, 18), card(T3, 14, 10)],
            "close": [card(T1, 1, 23), card(T2, 3, 21), card(T3, 14, 10)],
            "solo": [card(T1, 4, 20)],
        }
        seen = set()
        for slot in ("03", "05", "07", "09", "11", "13", "14"):
            for rows in boards.values():
                for prev in (None, {"rows": [card(T1, 12, 12), card(T2, 12, 12), card(T3, 16, 8)]}):
                    tid, text, _ = L.pick_middle(rows, slot, prev)
                    seen.add(tid)
                    self.assertQuoted(text, [T1, T2, T3])
                    self.assertNotIn("{", text)

    def test_addon_quotes_big_mover(self):
        # short names so the add-on fits the 220-character live budget
        T1, T2, T3 = "JJ", "ZZ", "QQ"
        rows = [card(T1, 5, 19), card(T2, 6, 18), card(T3, 9, 15)]
        prev = {"rows": [card(T1, 8, 16), card(T2, 6, 18), card(T3, 15, 9)]}
        for slot in ("11", "13"):
            tid, text, _ = L.pick_middle(rows, slot, prev)
            # Jeff t359u/t366u: the approved A3 lines and A3-6 (plus v4 tags) are longer, so the add-on is dropped by the
            # budget rule here; when it is kept, its team name must be quoted.
            if "+" in tid:
                self.assertQuoted(text, [T1, T2, T3])
            else:
                self.assertNotIn("Big mover", text)
        for add_id in ("A1-7", "A3-6"):
            add = L.T[add_id].format(big_mover=L.quote_team(T3), big_mover_gain="six")
            self.assertIn('"QQ"', add)
            self.assertNotIn("{", add)

    def test_rotation_keeps_quotes_once(self):
        rows = [card(T1, 8, 16), card(T2, 11, 13), card(T3, 14, 10)]
        tid, text, _ = L.pick_middle(rows, "03", None)
        new, note = L.choose_opener_variant(tid, text, text)
        self.assertIn("opener rotated", note)
        self.assertQuoted(new, [T1, T2, T3])


class Bingo(unittest.TestCase):
    def test_bingo_texts(self):
        for w in ("1st", "2nd", "3rd"):
            t = L.bingo_text(w, T1)
            self.assertIn(f'"{T1}"!', t)
            self.assertNotIn("{", t)
            self.assertEqual(L.bingo_text(w, f'"{T1}"'), t)


class Custom(unittest.TestCase):
    def test_custom_text_quoting(self):
        N = [T1, T2]
        self.assertEqual(L.quote_names_in_text(f"Wow, {T1} leads!", N), f'Wow, "{T1}" leads!')
        self.assertEqual(L.quote_names_in_text(f'Wow, "{T1}" leads!', N), f'Wow, "{T1}" leads!')
        self.assertEqual(L.quote_names_in_text(f"{T1}s lead", N), f"{T1}s lead")
        self.assertEqual(L.quote_names_in_text(f"{T1} and {T2} tied", N), f'"{T1}" and "{T2}" tied')


class PrepareCustom(unittest.TestCase):
    def test_prepare_custom_text_quotes_board_names(self):
        with tempfile.TemporaryDirectory() as d:
            old = (L.WORK, L.REPO, L.read_board, sys.argv)
            try:
                L.WORK, L.REPO = Path(d) / "work", Path(d) / "repo"
                L.REPO.mkdir()
                L.read_board = lambda name: [card(T1, 5, 19), card(T2, 6, 18)]
                sys.argv = ["live_update.py", "prepare", "--run", "q", "--slot", "03", "--event-key", "ev", "--fresh",
                            "--text", f"Checking the board... as of my last peek, {T1} and {T2} are neck and neck."]
                with contextlib.redirect_stdout(io.StringIO()):
                    rc = L.main()
                self.assertEqual(rc, 0)
                st = L.load_state("q")
                self.assertIn(f'"{T1}" and "{T2}"', st["text"], st["text"])
            finally:
                L.WORK, L.REPO, L.read_board, sys.argv = old


if __name__ == "__main__":
    unittest.main()
