"""Unit tests: approved Act 1 live-middle templates (Jeff t207u-t209u), opener freshness rotation, and the
prepare --text custom override (Jeff t210u). No network: the board read and the work dir are stubbed/temporary."""
import contextlib
import io
import json
import os
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import live_update as L  # noqa: E402

APPROVED = {
    "A1-1": "Bingo update! On the latest board, {leader_team} leads with {leader_marked}. {open_spots} still up for grabs. I smell competition... [mischievously] smells like cookies.",
    "A1-2": "Lights must be bright out there! {leader_team} is posting some big numbers, but {runner_up} isn't taking it sitting down. Just {gap} back, last I peeked. [excited] Drama!",
    "A1-3": "Checking the board... as of my last peek, {leader_team} and {runner_up} are {gap} apart. {open_spots} still up for grabs. [excited] I LOVE it here.",
    "A1-4": "It's a sprint to the podium, with {leader_team} way out front at {leader_marked}. {open_spots} still up for grabs. [mischievously] Pending North Pole review!",
    "A1-5": "Let's check our leaderboard! Last I checked, {tied_teams} are tied at {tied_marked}. They're hitched up like reindeer... [mischievously] Even Rudolph can't see who's winning.",
    "A1-6": "Bingo update! {close_team} is {needed_to_win} from bingo on the latest board! {open_spots} still up for grabs. [excited] No celebrating YET!",
    "A1-7": "Big mover: {big_mover} just jumped {big_mover_gain} squares. That's not a comeback... [excited] that's a sequel.",
}
JEFF_OPENERS = ["Bingo update!", "Checking the board...", "Let's check our leaderboard!",
                "It's a sprint to the podium", "Lights must be bright out there!", "CODE RED!"]


def card(team, needed, marked, cid=None):
    return {"card_id": cid or team, "team": team, "needed": needed, "marked": marked, "locked": False}


class TemplateTextTests(unittest.TestCase):
    def test_a1_texts_exact(self):
        for k, v in APPROVED.items():
            self.assertEqual(L.T[k], v, k)

    def test_a2_a3_unchanged(self):
        self.assertEqual(L.T["A2-1"], "Bingo update! Last I checked, {leader_team} has {leader_marked}. {open_spots} still up for grabs. The mix is rising... [excited] and so is this race!")
        self.assertEqual(L.T["A2-2"], "Lights must be bright out there! Last I checked, {close_team} is {needed_to_win} from bingo! {open_spots} still up for grabs. [excited] Heat's going UP!")
        self.assertEqual(L.T["A2-3"], "It's a sprint to the podium! Last I checked, {leader_team} is way out front with {leader_marked}. {open_spots} still up for grabs. Pending North Pole review... [excited] and the heat is ON!")
        self.assertEqual(L.T["A3-1"], "Checking the board... {leader_team} has {leader_marked}, and {runner_up} is {gap} back! {open_spots} still up for grabs! [excited] Roof's SHAKING!")
        self.assertEqual(L.T["A3-2"], "Let's check our leaderboard! {close_team} is {needed_to_win} from bingo! {open_spots} still up for grabs! Cards up... [nervous] do NOT blink!")
        self.assertEqual(L.T["A3-3"], "CODE RED! {close_team} needs just {needed_to_win}! {open_spots} still up for grabs! [nervous] Is it as tense out there as it is in here?")
        self.assertEqual(L.T["A3-4"], "Lights must be bright out there! {leader_team} is way out front with {leader_marked}! {open_spots} still up for grabs. Pending North Pole review... [excited] and the workshop is ROARING!")
        self.assertEqual(L.T["A3-5"], "It's a sprint to the podium! {tied_teams} are tied at {tied_marked}! {open_spots} still up for grabs. Elf Code, rule nine: a tie is double the awesome... now somebody BREAK it!")
        self.assertEqual(L.T["A3-6"], "Big mover: {big_mover} just jumped {big_mover_gain} squares! That's not a comeback... [excited] that's a LAUNCH!")

    def test_variant_pools_use_only_jeff_openers_and_keep_a_hedge(self):
        for tid, variants in L.OPENER_VARIANTS.items():
            self.assertTrue(L.T[tid].startswith(variants[0]), tid)
            self.assertGreaterEqual(len(variants), 2, tid)
            for v in variants:
                self.assertIn(L.opener_of(v), JEFF_OPENERS, f"{tid}: {v}")
        for tid in L.OPENER_VARIANTS:
            low = L.T[tid].lower()
            if tid.startswith("A3-") and tid != "A3-4":
                continue   # Jeff t359u-t364u: "Last I checked" dropped from the approved A3 lines
            self.assertTrue(any(h in low for h in L.HEDGES), tid)


class OpenerTests(unittest.TestCase):
    def test_opener_detection(self):
        self.assertEqual(L.opener_of("Bingo update! On the latest board, X"), "Bingo update!")
        self.assertEqual(L.opener_of("It's a sprint to the podium, with X"), "It's a sprint to the podium")
        self.assertEqual(L.opener_of("Last I checked, X"), "Last I checked,")
        self.assertEqual(L.opener_of("Something else"), "")

    def _render(self, tid):
        v = {"leader_team": "Team Jingle Jammers", "leader_marked": "ten squares", "runner_up": "The Penoyers",
             "gap": "one square", "tied_teams": "Team Jingle Jammers and The Penoyers", "tied_marked": "ten squares",
             "close_team": "Team Jingle Jammers", "needed_to_win": "one square", "open_spots": "All three spots",
             "big_mover": "The Penoyers", "big_mover_gain": "four"}
        return L.T[tid].format(**v)

    def test_same_template_twice_rotates(self):
        for tid in L.OPENER_VARIANTS:
            text = self._render(tid)
            prev = text + " Jingle UP!"          # same template used last time, same opener
            new, note = L.choose_opener_variant(tid, text, prev)
            self.assertNotEqual(new, text, tid)
            self.assertNotEqual(L.opener_of(new), L.opener_of(prev), tid)
            self.assertIn("opener rotated", note)
            if not (tid.startswith("A3-") and tid != "A3-4"):
                self.assertTrue(any(h in new.lower() for h in L.HEDGES), f"{tid}: hedge lost: {new}")

    def test_different_previous_opener_keeps_primary(self):
        text = self._render("A1-6")   # primary "Bingo update!"
        new, note = L.choose_opener_variant("A1-6", text, "Lights must be bright out there! X")
        self.assertEqual(new, text)
        self.assertEqual(note, "")

    def test_legacy_previous_opener_keeps_primary(self):
        text = self._render("A1-1")
        new, _ = L.choose_opener_variant("A1-1", text, "Last I checked, Team Jingle Jammers is one square from bingo!")
        self.assertEqual(new, text)

    def test_no_previous_keeps_primary(self):
        text = self._render("A1-4")
        self.assertEqual(L.choose_opener_variant("A1-4", text, None)[0], text)

    def test_addon_preserved(self):
        text = self._render("A1-6")
        addon = " Big mover: The Penoyers just jumped four squares. That's not a comeback... that's a sequel."
        new, note = L.choose_opener_variant("A1-6+A1-7", text + addon, text)
        self.assertTrue(new.endswith(addon), new)
        self.assertIn("opener rotated", note)

    def test_a2_rotated_since_t349u(self):
        # Jeff t349u: the approved A2 lines carry baked-in openers, so A2 now rotates like Act 1.
        text = L.T["A2-1"].format(leader_team="A", leader_marked="ten squares", open_spots="All three spots")
        new, note = L.choose_opener_variant("A2-1", text, text)
        self.assertNotEqual(new, text)
        self.assertIn("opener rotated", note)
        self.assertTrue(new.endswith("All three spots still up for grabs. The mix is rising... [excited] and so is this race!"), new)


TEAMS = ["Team Jingle Jammers", "The Penoyers", "Team Sleigh Bells"]


def render_variant(tid, head, t1, t2):
    V = {"leader_team": t1, "leader_marked": "twelve squares", "runner_up": t2, "gap": "two squares",
         "tied_teams": f"{t1} and {t2}", "tied_marked": "twelve squares", "close_team": t1,
         "needed_to_win": "two squares", "open_spots": "All three spots"}
    base = L.T[tid].format(**V)
    primary = L.OPENER_VARIANTS[tid][0]
    m = L.head_prefix_regex(primary).match(base)
    vals = {}
    for n, v in zip(L.PH_RE.findall(primary), m.groups()):
        vals.setdefault(n, v)
    return head.format(**vals) + base[m.end():]


class BudgetAndSingleOpenerTests(unittest.TestCase):
    def test_outro_kept_for_every_a1_primary_and_alternate_with_spot_3_leadin(self):
        self.assertTrue(L.LEADINS["03"])
        for tid in L.OPENER_VARIANTS:
            for head in L.OPENER_VARIANTS[tid]:
                for t1 in TEAMS:
                    for t2 in TEAMS:
                        if t1 == t2:
                            continue
                        mid = render_variant(tid, head, t1, t2)
                        live = mid + " " + L.OUTROS["03"]
                        if tid == "A3-5":
                            # Jeff t359u: the approved A3-5 tie line is long; with long team names + outro it can pass 220,
                            # and prepare then drops the outro (existing fallback). The line itself must fit.
                            self.assertLessEqual(len(mid), L.MAX_LIVE_CHARS, mid)
                            continue
                        self.assertLessEqual(len(live), L.MAX_LIVE_CHARS, live)
                        checks = L.freshness_checks(live, None, L.LEADINS["03"])
                        self.assertTrue(any(c.startswith("OK: live piece") for c in checks), checks)

    def test_no_alternate_with_two_pool_openers(self):
        for tid, heads in L.OPENER_VARIANTS.items():
            for head in heads:
                found = L.pool_openers_in(head)
                self.assertEqual(len(found), 1, f"{tid}: {head} -> {found}")
        for tid, text in L.T.items():
            if tid.startswith("A1-"):
                self.assertLessEqual(len(L.pool_openers_in(text)), 1, tid)

    def test_stacked_opener_detection(self):
        self.assertEqual(len(L.pool_openers_in("Bingo update! Lights must be bright out there! X is posting some big numbers.")), 2)
        self.assertEqual(len(L.pool_openers_in("Checking the board... It's a sprint to the podium, with X way out front.")), 2)
        # "Last I checked," inside A1-5 is the approved hedge, not a second opener
        self.assertEqual(len(L.pool_openers_in("Let's check our leaderboard! Last I checked, A and B are tied at ten squares.")), 1)


class PreviousClipTests(unittest.TestCase):
    def test_previous_from_manifest_same_event_newest(self):
        with tempfile.TemporaryDirectory() as d:
            repo = Path(d)
            (repo / "manifest.json").write_text(json.dumps({"live": [
                {"event_key": "ev", "file": "a", "created_at": "2026-12-07T01:00:00Z", "text": "Bingo update! first"},
                {"event_key": "other", "file": "b", "created_at": "2026-12-07T03:00:00Z", "text": "Checking the board... other"},
                {"event_key": "ev", "file": "c", "created_at": "2026-12-07T02:00:00Z", "text": "Lights must be bright out there! second"},
            ]}))
            old = L.REPO
            try:
                L.REPO = repo
                t, src = L.previous_live_text("ev")
                self.assertEqual(t, "Lights must be bright out there! second")
                self.assertIsNone(L.previous_live_text("none")[0])
            finally:
                L.REPO = old


class PrepareTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        d = Path(self.tmp.name)
        self.old = (L.WORK, L.REPO, L.read_board)
        L.WORK = d / "work"
        L.REPO = d / "repo"
        L.REPO.mkdir()
        (L.REPO / "manifest.json").write_text(json.dumps({"live": [
            {"event_key": "ev", "file": "live/ev/03-x.mp3", "created_at": "2026-12-07T02:00:00Z",
             "text": "Bingo update! Team Jingle Jammers is one square from bingo on the latest board! All three spots still up for grabs. No celebrating YET! Jingle UP!"}]}))
        # close-to-bingo board -> A1-6 (primary opener "Bingo update!", same as the previous clip)
        L.read_board = lambda name: [card("Team Jingle Jammers", 1, 10), card("The Penoyers", 6, 3)]

    def tearDown(self):
        L.WORK, L.REPO, L.read_board = self.old
        self.tmp.cleanup()

    def run_prepare(self, *extra):
        argv = ["live_update.py", "prepare", "--run", "t", "--slot", "03", "--event-key", "ev", "--fresh", *extra]
        old_argv = sys.argv
        buf = io.StringIO()
        try:
            sys.argv = argv
            with contextlib.redirect_stdout(buf):
                rc = L.main()
        finally:
            sys.argv = old_argv
        return rc, buf.getvalue(), L.load_state("t")

    def test_prepare_rotates_opener(self):
        rc, out, st = self.run_prepare()
        self.assertEqual(rc, 0)
        self.assertTrue(st["text"].startswith('Checking the board... "Team Jingle Jammers" is one square from bingo on the latest board!'), st["text"])
        # Jeff t213u: the budget counts only the live piece (middle + outro), so the outro is kept
        self.assertTrue(st["text"].endswith("Jingle UP!"), st["text"])
        self.assertIn("opener rotated", out)
        self.assertIn("OK: live piece", out)

    def test_prepare_custom_text(self):
        rc, out, st = self.run_prepare("--text", "Checking the board... as of my last peek, the elves are neck and neck.")
        self.assertEqual(rc, 0)
        self.assertEqual(st["text"], "Checking the board... as of my last peek, the elves are neck and neck. Jingle UP!")
        self.assertTrue(st["template"].startswith("custom"))
        self.assertIn("OK: freshness hedge present", out)

    def test_prepare_custom_text_warns(self):
        rc, out, st = self.run_prepare("--text", "Bingo update! WOW the board is WILD and HOT and LOUD tonight.")
        self.assertEqual(rc, 0)
        self.assertIn("WARNING: no freshness hedge", out)
        self.assertIn("WARNING: starts with the same opener", out)
        self.assertIn("WARNING: 4 capped words (WOW, WILD, HOT, LOUD)", out)

    def test_prepare_without_previous_clip_uses_primary(self):
        (L.REPO / "manifest.json").write_text(json.dumps({"live": []}))
        rc, out, st = self.run_prepare()
        self.assertTrue(st["text"].startswith('Bingo update! "Team Jingle Jammers"'), st["text"])
        self.assertNotIn("opener rotated", out)

    def test_prepare_custom_text_stacked_openers_warns(self):
        rc, out, st = self.run_prepare("--text", "Bingo update! Lights must be bright out there! On the latest board, X leads.")
        self.assertEqual(rc, 0)
        self.assertIn("WARNING: 2 openers stacked", out)

    def test_prepare_custom_text_already_has_outro(self):
        rc, out, st = self.run_prepare("--text", "Checking the board... on the latest board, it is close. Jingle UP!")
        self.assertEqual(st["text"].count("Jingle UP!"), 1)


if __name__ == "__main__":
    unittest.main()
