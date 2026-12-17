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
        t = L.combined_bingo_text("The Penoyers", "Team Sleigh Bells")
        # Jeff t377u: approved exactly as written
        self.assertEqual(t, '[excited] We have a BINGO! Make that TWO bingos! First place goes to... "The Penoyers"! '
                            'And second place goes to... "Team Sleigh Bells"! Pending North Pole review... Jingle UP!')
        self.assertTrue(L.COMBINED_BINGO_DRAFT_APPROVED)
        self.assertNotIn("Last I checked", t)
        self.assertFalse(hasattr(L, "COMBINED_BINGO_DRAFT_ALT"))

    def test_existing_bingo_texts_unchanged(self):
        self.assertEqual(L.bingo_text("1st", "The Penoyers"), '[excited] We have a BINGO! Last I checked, first place goes to... "The Penoyers"!')


class NamingTests(unittest.TestCase):
    def test_combined_name_matches_helper_pattern(self):
        self.assertEqual(L.COMBINED_CLIP_RE.match(C).group(1) + ".mp3", A)
        helper = (Path(__file__).resolve().parents[2] / "helper" / "DJSanta.ps1").read_text(encoding="utf-8-sig")
        self.assertIn("next-c12-next-", helper)
        pub = (Path(__file__).resolve().parents[1] / "publish_live_clip.py").read_text(encoding="utf-8")
        self.assertIn('tag = f"c{variant}-" + supersedes[:-4] + "--"', pub)
        self.assertIsNone(L.COMBINED_CLIP_RE.match(A))
        self.assertTrue(re.match(r"^next-", C))


if __name__ == "__main__":
    unittest.main()


LONG = "The Extremely Long Christmas Team Name"


class NewVariantTests(unittest.TestCase):
    def test_drafts_rules(self):
        t23 = L.combined_bingo_text("", LONG, LONG, "23")
        t123 = L.combined_bingo_text(LONG, LONG, LONG, "123")
        for t in (t23, t123):
            self.assertTrue(t.startswith("[excited]"))
            self.assertIn(f'"{LONG}"', t)
            self.assertNotIn("Pending North Pole review", t)   # Jeff t378u: the 3rd tail opens with it
            self.assertNotIn("<break", t)
            self.assertNotIn("[pause", t)
            self.assertLessEqual(len(t), L.MAX_LIVE_CHARS)
            self.assertEqual(t.count("["), 1)   # sparing tags: one [excited]
        # Jeff t378u: approved exactly as written
        self.assertEqual(t23, f'[excited] Bingo number TWO... and make that THREE! Second place goes to... "{LONG}"! '
                              f'And third place goes to... "{LONG}"!')
        self.assertEqual(t123, f'[excited] We have a BINGO! Make that THREE bingos! First place goes to... "{LONG}"! '
                               f'Second place goes to... "{LONG}"! And third place goes to... "{LONG}"!')
        self.assertTrue(L.COMBINED_23_DRAFT_APPROVED)
        self.assertTrue(L.COMBINED_123_DRAFT_APPROVED)

    def test_names(self):
        self.assertEqual(L.combined_info(C), ("12", A))
        c23 = f"next-c23-{B[:-4]}--20261218T201700Z.mp3"
        self.assertEqual(L.combined_info(c23), ("23", B))
        c123 = f"next-c123-{C[:-4]}--20261218T201800Z.mp3"
        self.assertEqual(L.combined_info(c123), ("123", C))
        self.assertIsNone(L.combined_info(A))
        helper = (Path(__file__).resolve().parents[2] / "helper" / "DJSanta.ps1").read_text(encoding="utf-8-sig")
        self.assertIn(L.COMBINED_ANY_RE.pattern.replace("\\\\", "\\"), helper)


C23 = f"next-c23-{B[:-4]}--20261218T201700Z.mp3"
C123 = f"next-c123-{A[:-4]}--20261218T201700Z.mp3"
C123B = f"next-c123-{C[:-4]}--20261218T201800Z.mp3"
F15 = "15-20261218T202200Z.mp3"


def clip15(name, minute):
    return {"slot": "15", "event_key": EK, "url": f"https://example/live/{EK}/{name}", "created_at": at(minute)}


class ThirdStatusTests(unittest.TestCase):
    def verdict(self, clips, events):
        return L.bingo_status(EK, clips, GL + events, "3rd")

    def test_second_waiting_says_c23(self):
        v, lines = self.verdict([clip(A, 10), clip(B, 14)], [ev("clip_played", 12, A)])
        self.assertEqual(v, "WAITING")
        self.assertTrue(any("record COMBINED 2nd+3rd" in ln for ln in lines))
        self.assertTrue(any(f"--combined-supersedes {B} --combined-variant 23" in ln for ln in lines))

    def test_first_waiting_says_c123(self):
        v, lines = self.verdict([clip(A, 10)], [])
        self.assertEqual(v, "WAITING")
        self.assertTrue(any("record COMBINED 1st+2nd+3rd" in ln for ln in lines))
        self.assertTrue(any(f"--combined-supersedes {A} --combined-variant 123" in ln for ln in lines))

    def test_c12_waiting_says_c123_replacing_c12(self):
        v, lines = self.verdict([clip(A, 10), clip(C, 13)], [])
        self.assertEqual(v, "WAITING")
        self.assertTrue(any(f"--combined-supersedes {C} --combined-variant 123" in ln for ln in lines))

    def test_both_played_says_normal_third(self):
        v, lines = self.verdict([clip(A, 10), clip(B, 14)], [ev("clip_played", 12, A), ev("clip_played", 16, B)])
        self.assertEqual(v, "PLAYED")
        self.assertTrue(any("normal 3rd bingo" in ln for ln in lines))

    def test_c12_played_says_normal_third(self):
        v, _ = self.verdict([clip(A, 10), clip(C, 13)], [ev("clip_played", 15, C)])
        self.assertEqual(v, "PLAYED")

    def test_c23_waiting_and_played(self):
        v, _ = self.verdict([clip(A, 10), clip(B, 14), clip(C23, 17)], [ev("clip_played", 12, A)])
        self.assertEqual(v, "THIRD_WAITING")
        v, _ = self.verdict([clip(A, 10), clip(B, 14), clip(C23, 17)],
                            [ev("clip_played", 12, A), ev("spot_start", 19, f"GAME OVER (3rd bingo): final live {C23} + 3rd-bingo tail")])
        self.assertEqual(v, "THIRD_DONE")

    def test_c123_via_c12_played(self):
        v, _ = self.verdict([clip(A, 10), clip(C, 13), clip(C123B, 18)], [ev("clip_played", 20, C123B)])
        self.assertEqual(v, "THIRD_DONE")

    def test_c23_race(self):
        v, lines = self.verdict([clip(A, 10), clip(B, 14), clip(C23, 17)], [ev("clip_played", 12, A), ev("clip_played", 16, B)])
        self.assertEqual(v, "RACE")
        self.assertTrue(any("ACTION: publish a normal 3rd bingo (slot 15" in ln for ln in lines))

    def test_c123_race_needs_second_then_third(self):
        v, lines = self.verdict([clip(A, 10), clip(C123, 17)], [ev("clip_played", 12, A)])
        self.assertEqual(v, "RACE")
        self.assertTrue(any("normal 2nd bingo" in ln and "normal 3rd bingo" in ln for ln in lines))

    def test_normal_third_done(self):
        v, _ = self.verdict([clip(A, 10), clip(B, 14), clip15(F15, 22)],
                            [ev("clip_played", 12, A), ev("clip_played", 16, B), ev("clip_played", 23, F15, "15")])
        self.assertEqual(v, "THIRD_DONE")

    def test_second_waiting_default_for_notes_it(self):
        v, lines = L.bingo_status(EK, [clip(A, 10), clip(B, 14)], GL + [ev("clip_played", 12, A)])
        self.assertEqual(v, "SECOND_WAITING")
        self.assertTrue(any("--for 3rd" in ln for ln in lines))
