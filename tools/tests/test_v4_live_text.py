"""Unit tests: bingo-night live text for eleven_v4 (Jeff t365u/t366u): model eleven_v4, no <break> or [pause] markers,
approved punctuation kept, quoted team names, sparse v4 vocal tags."""
import json
import re
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))
import live_update as L  # noqa: E402

TAG_RE = re.compile(r"\[[^\]]+\]")
ALLOWED = {"[excited]", "[nervous]", "[shouting]", "[mischievously]", "[laughs]"}


class V4LiveText(unittest.TestCase):
    def test_model(self):
        self.assertEqual(L.MODEL_ID, "eleven_v4")
        self.assertEqual(L.mcp_call("x")["arguments"]["model_id"], "eleven_v4")

    def test_break_and_pause_dropped(self):
        self.assertEqual(L.v4_live_text('a <break time="0.3s" /> b [pause] c'), "a b c")
        self.assertEqual(L.v4_live_text("to... <break/> X"), "to... X")

    def test_bingo_texts_clean_and_quoted(self):
        for w, team in (("1st", "Snow Problem"), ("2nd", "The Reindeer Games"), ("3rd", "O'Brien Crew")):
            t = L.bingo_text(w, team)
            self.assertNotIn("<break", t)
            self.assertNotIn("[pause]", t.lower())
            self.assertIn(f'"{team}"', t)
            self.assertLessEqual(len(TAG_RE.findall(t)), 2, t)
            for tag in TAG_RE.findall(t):
                self.assertIn(tag, ALLOWED)

    def test_templates_tags(self):
        for k, v in L.T.items():
            self.assertNotIn("<break", v, k)
            self.assertNotIn("[pause]", v.lower(), k)
            tags = TAG_RE.findall(v)
            self.assertLessEqual(len(tags), 2, k)
            for tag in tags:
                self.assertIn(tag, ALLOWED, k)
            self.assertFalse(v.startswith("["), k)   # tags sit right before the words they color, not before the opener

    def test_bingo_templates_json_model(self):
        d = json.loads((ROOT / "tools" / "bingo_templates.json").read_text(encoding="utf-8"))
        self.assertEqual(d["voice"]["model_id"], "eleven_v4")
        for k in ("1st", "2nd", "3rd"):
            self.assertNotIn("<break", d["bingo"][k]["live_text"])


if __name__ == "__main__":
    unittest.main()
