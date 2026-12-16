"""Combined 1st+2nd bingo (Jeff pt376u, Dec 16 2026): bingo-status verdicts, draft template rules, combined clip naming."""
import datetime as dt
import re
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import live_update as L  # noqa: E402

EK = "clb-rehearsal-1"
UTC = dt.timezone.utc
A = "next-20261218T201000Z.mp3"
B = "next-20261218T201400Z.mp3"
C = "next-c12-next-20261218T201000Z--20261218T201300Z.mp3"


def at(minute):
    return dt.datetime(2026, 12, 18, 20, minute, tzinfo=UTC).isoformat()


def clip(name, minute):
    return {"slot": "next", "event_key": EK, "url": f"https://example/live/{EK}/{name}", "created_at": at(minute)}


def ev(kind, minute, detail, slot="next"):
    return {"kind": kind, "at": at(minute), "detail": detail, "slot": slot}


GL = [ev("go_live", 0, "mode=live", "")]


class StatusTests(unittest.TestCase):
    def verdict(self, clips, events):
        return L.bingo_status(EK, clips, GL + events)

    def test_waiting_says_combined(self):
        v, lines = self.verdict([clip(A, 10)], [])
        self.assertEqual(v, "WAITING")
        self.assertIn("1st bingo WAITING: record COMBINED", lines)
        self.assertTrue(any(f"--combined-supersedes {A}" in ln for ln in lines))

    def test_played_says_normal_second(self):
        v, lines = self.verdict([clip(A, 10)], [ev("clip_played", 12, f"{A}; first seen x")])
        self.assertEqual(v, "PLAYED")
        self.assertIn("1st bingo PLAYED: record a normal 2nd bingo", lines)

    def test_spot_start_counts_as_started(self):
        v, _ = self.verdict([clip(A, 10)], [ev("spot_start", 11, f"live {A} (slot next) + 1st-bingo tail bingo-1st-tail.mp3; mode=pause")])
        self.assertEqual(v, "PLAYED")

    def test_race_says_publish_normal_second(self):
        v, lines = self.verdict([clip(A, 10), clip(C, 13)], [ev("clip_played", 11, A)])
        self.assertEqual(v, "RACE")
        self.assertTrue(any("publish a normal 2nd bingo" in ln for ln in lines))

    def test_combined_played_covers_both(self):
        v, lines = self.verdict([clip(A, 10), clip(C, 13)], [ev("clip_played", 15, C)])
        self.assertEqual(v, "COMBINED_PLAYED")

    def test_events_before_latest_go_live_ignored(self):
        events = [ev("clip_played", 1, A)]  # earlier run
        events += [ev("go_live", 5, "mode=live", "")]
        v, _ = L.bingo_status(EK, [clip(A, 10)], events)
        self.assertEqual(v, "WAITING")

    def test_no_bingo_yet(self):
        v, _ = self.verdict([], [])
        self.assertEqual(v, "NONE")


class DraftTests(unittest.TestCase):
    def test_draft_rules(self):
        for alt in (False, True):
            t = L.combined_bingo_text("The Penoyers", "Team Sleigh Bells", alt)
            self.assertTrue(t.startswith("[excited]"))
            self.assertIn('"The Penoyers"', t)
            self.assertIn('"Team Sleigh Bells"', t)
            self.assertIn("Pending North Pole review", t)
            self.assertNotIn("<break", t)
        self.assertFalse(L.COMBINED_BINGO_DRAFT_APPROVED)  # flip only when Jeff approves the wording

    def test_existing_bingo_texts_unchanged(self):
        self.assertEqual(L.bingo_text("1st", "The Penoyers"), '[excited] We have a BINGO! Last I checked, first place goes to... "The Penoyers"!')


class NamingTests(unittest.TestCase):
    def test_combined_name_matches_helper_pattern(self):
        self.assertEqual(L.COMBINED_CLIP_RE.match(C).group(1) + ".mp3", A)
        helper = (Path(__file__).resolve().parents[2] / "helper" / "DJSanta.ps1").read_text(encoding="utf-8-sig")
        self.assertIn(r"^next-c12-(next-\d{8}T\d{6}Z(?:-\d+)?)--\d{8}T\d{6}Z(?:-\d+)?\.mp3$", helper)
        pub = (Path(__file__).resolve().parents[1] / "publish_live_clip.py").read_text(encoding="utf-8")
        self.assertIn('tag = "c12-" + supersedes[:-4] + "--"', pub)
        self.assertIsNone(L.COMBINED_CLIP_RE.match(A))
        self.assertTrue(re.match(r"^next-", C))


if __name__ == "__main__":
    unittest.main()
