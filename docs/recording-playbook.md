# Recording playbook: lessons learned and best practices

Captured Dec 11, 2026 at Jeff's request (t238u), from spot 1 through spot 5, the stingers and the Santa handoff. Use it before every new recording. The long-form history and the spot 1 analysis live in `docs/run-of-show.md` under "Delivery style guide".

## Approval and credits
1. **Script approval does not mean "go record".** Record only when Jeff says to, and only what he names: one take, one clip.
2. **Always run the price preview before generating.** Never estimate at about 1 credit per character. Real bills have ranged widely: spot 5 take 2 was 103 credits for about 105 characters, but take 3, a slightly longer script, was 52.5. Break tags and the model's billing both move the number.
3. **If the preview is over the approved amount, stop and ask.** S-AP billed 291 against an approved ~280, which should have been a question first.
4. Use `generations_count` 1 and one take per approval. Log every bill in the run-of-show ledger.

## Voices and models
5. **Elf King uses Tyler Cruz (`SA7eD52NRr8WAehitVt1`) on `eleven_multilingual_v2`.** He never gets audio tags like `[bored]` or `[sighing]`. That model doesn't support them and may read them aloud.
6. **Santa (Jeff's clips) uses the v4 model**, which does support audio tags. Jeff makes these himself. We treat them as his audio.
7. **Phoneme tags don't work on multilingual v2.** To fix a pronunciation, respell it phonetically. "Yooo" read as "oo" (moon), and "Yohhh" fixed it on the first try.

## Script markup that works
8. **CAPS on one or two punch words.** Use about 3 per short spot at most, with the punchline taking priority. Take 3 of spot 5 (`OFFICIAL`, `ON`, `PENCIL`, `ERASES`) landed where take 1's lowercase version didn't.
9. **Breaks shape the read more than the words do.**
   - Use 0.3 s for a micro beat.
   - Use 0.4–0.6 s between beats of a joke. Spot 5 got its rhythm from 0.6 s after the setup and 0.4 s before the payoff.
   - Use 0.7 s before a final command (S-AP's "DROP it!").
   - Save 1–1.5 s thinking breaks for spot 1's flustered takeover.
10. **Use an ellipsis only for a real trailing thought or hesitation.** For example: "Naughty list update...", "In PENCIL…".
11. **Pauses taper through the night.** Elf King gets more polished after spot 1, so don't copy spot 1's pause density.
12. **Never period-separate words for emphasis** ("WHEN. I. SAY."). Jeff found it unnatural.
13. Keep sentences short and complete. No verbatim Barney catchphrases, and no jokes at real kids.

## Processing and mix
14. **Elf King final chain (dry):** highpass 70, two-pass loudnorm to −16 LUFS (TP −1.5), a 0.3 s tail and a 0.15 s fade. No reverb unless Jeff asks for a distance effect.
15. **SFX go only in pre-recorded clips.** Jeff's SFX stay dry, with gain and timing changes only.
16. **Jeff's own clips (like Santa): gain and highpass only, no limiting or loudnorm.** We tried a light limit with +2.6 dB on the Santa handoff, and Jeff found it too loud. He wants sleepy Santa quieter and gets him heard with a deeper duck instead (`duck_level` 0.28 vs the standard 0.40).
17. **Split live boards:** the lead-in is pre-recorded, then a 0.8 s seam into the live middle. Build an assembled sample for Jeff's listen, with the live sample loudness-matched.

## Files and versioning
18. **Never overwrite a take.** Back up the previous final as `clips/raw/<clip>-takeN-final.mp3`. Raw generations stay as `clips/raw/<clip>-takeN.mp3`.
19. Update `tools/clip_scripts.json`, the run-of-show row, the ledger and the change log with every take. Mark a clip FINAL only after Jeff says so for that specific clip. If his approval could mean more than one clip, ask which.

## Wiring and timing
20. **Wire a new clip into BOTH `helper/run-of-show.json` (the night list) and `helper/run-of-show.dryrun.json`.** The Santa handoff only went into the night list at first, so the dry run skipped it.
21. **Cue math for a clip that straddles a song change:**
    - `before_end_seconds` is at least clip length minus the allowed spill into the next song, plus about 1–2 s of margin.
    - Song-title detection can run late, and the track tables can be off by about 1 s.
    - Spots fire 5.9 s and stingers 5 s before the end, except where a clip pins its own value (S-SH uses 10.5 s).
22. After any change to the helper or the night list: run `tools/check_pins.ps1` with `/workspace/pwsh/pwsh` on the box, plus the relevant sims and the unit tests. Then have Jeff pull the change and dry-run it.

## Lessons from Dec 11 batch (S-AI, spot 6, spot 7 lead-in, spot 5 take 3)
23. **All three Dec 11 batch clips (S-AI, spot 6, spot 7 lead-in) were first-take keepers** (Jeff t247u, FINAL), as was spot 5 lead-in take 3.
24. **Billing has been about 0.5 credit per billed character since Dec 11:** S-AI 64 (139 chars), spot 6 148.5 (330), spot 7 lead-in 117 (283), spot 5 take 3 52.5. Through Dec 9 it was about 1 credit per character. Estimate at 0.5 per character, but still always run the price preview before generating.
25. **Jeff's edit patterns that work:**
    - Open with a trailing "..." hook: "So...", "Reindeer drama update...", "Naughty list update...".
    - Put a 1 s break before a shouted payoff and after it ("DARN RIGHT I WON'T!").
    - Use 0.5 s between setup and reaction beats.
    - Use 1 s before the final turn ("Not worried. <break time="1s" /> OK... MILDLY worried.").
    - Use 0.5 s before a sign-off ("Elf King, back soon!").
26. **CAPS can go past the ~3-word guideline when the whole line is a deliberate shout.** "DARN RIGHT I WON'T" counts as one shout. Individual punch words are still capped one at a time.
27. **When Jeff writes ".5s", normalize it to "0.5s" silently.**
28. **Batch approved scripts and record them together after review.** Preview every script in the batch before generating any of them, and check the combined total against the cap.
29. **Dry-run list:** after recording, re-run `python3 tools/build_dryrun_list.py` so the dry run picks up the new clips (see the dry-run docs).
