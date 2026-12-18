"""Config tests for the Dec 17 story-map pins (Jeff t420u) and the post-rehearsal 2 fixes (Jeff pt451u/t448u): the spot 14 + S-JB
pair is removed (no 'pair' on spot 14, no 'after' on S-JB, in the night list and the generated dry-run list), spot 10 is no longer
guaranteed before the 1st bingo (no 'before_first_bingo'), spots 11-14 and OT1-OT4 sit on the confirmed story-map breaks, and every
recorded lead-in/stinger file the lists name exists."""
import json
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
DUR = json.loads((REPO / 'helper/track-durations.json').read_text(encoding='utf-8'))['tracks']


def slot_of(song):
    t = song['title'].lower(); a = song['artist'].lower()
    hits = []
    for tr in DUR:
        titles = [tr.get('title', ''), tr.get('catalog_title', '')]
        artists = [tr.get('artist', ''), tr.get('catalog_artist', '')]
        if any(t in x.lower() or x.lower() in t for x in titles if x) and any(a in x.lower() or x.lower() in a for x in artists if x):
            hits.append(tr['slot'])
    return hits


class PairTests(unittest.TestCase):
    def lists(self):
        return [json.loads((REPO / f).read_text(encoding='utf-8')) for f in ('helper/run-of-show.json', 'helper/run-of-show.dryrun.json')]

    def test_pair_removed(self):
        # Jeff t448u: "There is absolutely no reason for S-JB to be linked as a pair with 14. Nix that for sure."
        for ros in self.lists():
            items = {i['id']: i for i in ros['items']}
            st = {s['id']: s for s in ros['stingers']}
            self.assertNotIn('after', st['S-JB'])
            self.assertNotIn('pair', items['14'])
            self.assertNotEqual(items['14'].get('on_miss'), 'wait')
            for s_ in ros['stingers']:
                self.assertNotIn('after', s_, s_['id'])
            for it in ros['items']:
                self.assertNotIn('pair', it, it['id'])

    def test_spot_10_not_guaranteed_before_first_bingo(self):
        # Jeff pt451u: only bingo calls may play mid-song; spot 10 stays at its pinned break.
        for ros in self.lists():
            for it in ros['items']:
                self.assertNotIn('before_first_bingo', it, it['id'])

    def test_breaks_are_back_to_back(self):
        ros = self.lists()[0]
        items = {i['id']: i for i in ros['items']}
        st = {s['id']: s for s in ros['stingers']}
        (b14,) = items['14']['breaks']
        to14 = slot_of(b14['to']); from_jb = slot_of(st['S-JB']['break']['from'])
        self.assertLess(to14[0], from_jb[0])                    # spot 14 lands before the song S-JB leaves (any time after)
        self.assertEqual(slot_of(st['S-JB']['break']['to']), [from_jb[0] + 1])
        self.assertEqual(slot_of(b14['from']), [to14[0] - 1])

    def test_no_other_spot_on_spot_14_break(self):
        ros = self.lists()[0]
        b14 = slot_of(ros['items'][[i['id'] for i in ros['items']].index('14')]['breaks'][0]['from'])
        for it in ros['items']:
            if it['id'] == '14':
                continue
            for b in it.get('breaks', []):
                self.assertNotEqual(slot_of(b['from']), b14, f"spot {it['id']} shares spot 14's break")

    def test_story_map_pins_dec_17(self):
        # Story map confirmed Dec 17, 2026 (Jeff t420u).
        want = {'11': [24], '12': [25], '13': [27], '14': [28], 'OT1': [29], 'OT2': [30], 'OT3': [31], 'OT4': [32]}
        for ros in self.lists():
            items = {i['id']: i for i in ros['items']}
            for k, slots in want.items():
                if k not in items:
                    continue                                   # the dry-run list leaves OT1-OT4 out
                self.assertEqual([slot_of(b['from'])[0] for b in items[k]['breaks']], slots, k)
            for k in ('13', '14'):
                self.assertNotIn(items[k].get('on_miss'), ('skip', 'wait'), k)   # core spots are never dropped
        night = json.loads((REPO / 'helper/run-of-show.json').read_text(encoding='utf-8'))
        ids = [i['id'] for i in night['items']]
        self.assertEqual(ids[ids.index('10'):], ['10', '11', '12', '13', '14', 'OT1', 'OT2', 'OT3', 'OT4'])

    def test_recorded_files_exist(self):
        for ros in self.lists():
            for it in ros['items']:
                for k in ('file', 'leadin'):
                    if it.get(k) and it['id'] in ('12', '13', '14'):
                        self.assertTrue((REPO / it[k]).exists(), f"{it['id']} {k}: {it[k]}")
            for s in ros['stingers']:
                if s['id'] in ('S-BS', 'S-JB'):
                    self.assertTrue((REPO / s['file']).exists(), s['file'])


if __name__ == '__main__':
    unittest.main()


class DryRunOvertimeTests(unittest.TestCase):
    """Dec 15 decision (option 1): the dry-run list leaves OT1-OT4 out even though they are recorded, so the dry run
    ends right after S-JB."""
    def test_dryrun_has_no_overtime(self):
        dry = json.loads((REPO / 'helper/run-of-show.dryrun.json').read_text(encoding='utf-8'))
        self.assertFalse([i['id'] for i in dry['items'] if str(i['id']).startswith('OT')])
        self.assertEqual(dry['items'][-1]['id'], '14')
        self.assertIn('S-JB', [s['id'] for s in dry['stingers']])

    def test_night_list_keeps_overtime_wired(self):
        night = {i['id']: i for i in json.loads((REPO / 'helper/run-of-show.json').read_text(encoding='utf-8'))['items']}
        for k in ('OT1', 'OT2', 'OT3', 'OT4'):
            self.assertIn(k, night)
        self.assertEqual(night['OT2'].get('leadin'), 'clips/final/OT2-leadin.mp3')
        self.assertEqual(night['OT4'].get('leadin'), 'clips/final/OT4-leadin.mp3')
