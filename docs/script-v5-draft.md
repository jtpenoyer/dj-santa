# DJ Elf King: script v5 draft (delivery markup + expanded scenes)

> **SUPERSEDED, December 5, 2026.** Jeff was not on board with these revisions. He asked for focused changes to the old versions, a punch-up of the reused reindeer clip only, and then delivery markup. See `docs/script-v5.1-draft.md`. This file is kept as reference only.


**Status: DRAFT for Jeff. Nothing recorded, no ElevenLabs credits spent, nothing committed or pushed.** Written Dec 5, 2026. Source of truth for the current wording is `docs/run-of-show.md` v4.6 (Jeff's spot 1, SN-A/SN-B, sign-off and encore words are unchanged here); this file adds delivery markup (Part 1), expanded rewrites with the Reindeer Flight School arc (Part 2), and a credit table (Part 3).

Voice: ElevenLabs **Tyler Cruz, Cool Energetic DJ** (`SA7eD52NRr8WAehitVt1`), model `eleven_multilingual_v2`.

## How to read the markup (v2 has no [audio tags])

On Multilingual v2 emotion comes from the text itself: punctuation, pauses, caps, and sentence length. Per `/workspace/dj-elf-king/elevenlabs-delivery-guide.md`, these are the levers used below, and the limits I held myself to:

| Mark | Meaning here | Rule I followed |
|---|---|---|
| `<break time="0.3s" />` | A beat before a punchline or a button. Billed as 21 characters, plus its space. | Guide: max 3 s per break; **too many breaks in one generation can speed up the speech or add noise**. I kept new clips to at most about 1 break per 12 words and never more than 6 in a spot; boards get 1. Largest break used: 0.7 s (sign-off). |
| `...` | Hesitation, winding up, or a sheepish trail-off. | Guide: ellipses read as nervous or reluctant, so they are **only** on winded/reluctant/sheepish beats (spot 1 opening, SN-A, the sign-off, the encore) or a deliberate held beat. Never on a confident boast. |
| ` — ` (em dash) | A hard pivot or interruption. | Short pause, less consistent than a break, so used only where a pause is optional. |
| CAPS | One punch word per sentence, never a whole sentence (except Jeff's own `DJ ELF KING IS ON THE AIR!`). | Guide: reasonable to try on v2, then listen. At most 2 or 3 per clip. |
| `?` `!` | Rising inflection / energy. | SN-A gets none (guide: no exclamation marks on the reluctant read). |
| Short sentences | Each beat gets its own sentence so the model lands it. | |

**Settings (guide).** Hype clips: stability 0.35 to 0.45, similarity 0.75, style 0, speaker boost on, speed 1.0, pick the best of 2 to 3 takes. Serious (sign-off, SN-A): stability 0.50 to 0.60. **Live clips (generated at night, no audition): stability about 0.45 to 0.50**, because there is no second take.

**Heads-up from the repo.** `tools/generate_clip.py` currently sends `stability 0.35, similarity_boost 0.8, style 0.45`. The guide says to leave **style at 0** (style "has shown to make the model slightly less stable") and similarity at 0.75. I have not changed the code (not asked); it needs per-clip settings before any recording.

**Billed vs spoken.** ElevenLabs bills every character sent, including each `<break time="0.4s" />` tag (21 characters) and its spacing. "Billed" below is the exact length of the string we send; "spoken" is the same text with the tags and their spacing removed. Counts in the old docs use the same rule (spot 1: 677 billed, 633 spoken). Writing the tag as `<break time="0.4s"/>` (no space) would save 1 character per break; not done, to keep the locked texts diff-clean.

**Not changed in this draft:** helper code, `helper/run-of-show.json`, the manifest, and `docs/run-of-show.md`.

---

## Decisions needed from Jeff

1. **Credit OK.** Nothing is recorded until you say so. Totals are in Part 3 (current preferred plan: 6,503).
2. **Lean or full** on the expanded spots (Part 2). My recommendation is **full for the reindeer arc** (spots 2, 6, 10, 12, the 1st/2nd/3rd bingo lines, OT3) and **lean everywhere else**.
3. **Spot 1 markup.** Same words, 2 extra breaks and some punctuation (diff in Part 1). OK, or keep your original punctuation?
4. **Sign-off markup.** Same words. One 0.4 s break dropped (8 breaks become 7), the breaks around the apology and the hand-off each 0.1 s longer, "Santa... I'm sorry", and "all FIRE" as the single proud word (diff below). OK?
5. **The 1st-bingo line now doubles as the cover for the muted skip-burst into the final segment** (about 20 to 25 s). The helper has to un-mute exactly at the landing song (or at the clip end, whichever is later). Do you want me to spec that, or keep the line short?
6. **Optional photo-call bumper** over the first awards song (one ducked line). Awards currently have no DJ spots, so this is off unless you say yes.
7. **Spots 13 and 14 hardly ever play.** In the proposed order spot 12 lands at about 1:17, spot 13 at about 1:24 and spot 14 at about 1:31, but the first bingo is usually 75 to 90 minutes in. Spot 12 plays about 85% of nights, spot 13 about 40%, spot 14 almost never. So I front-loaded the reindeer arc (spots 2 to 12) and made the 1st, 2nd and 3rd bingo lines carry the payoff. Spot 14's crowbar beat is covered by the 1st-bingo line.
8. **Top Gun references.** Used, all light: Flight School, call signs, the tower, "Negative, the pattern is full", the Top Gun trophy, "full Maverick", wingman, afterburners, "next stop: the danger zone". No direct dialogue quotes beyond the already-approved "pattern is full". Keep, or dial back?

---

## The Reindeer arc: Reindeer Flight School (Top Gun at the North Pole)

**Cast.** *Blitzen* is the hotshot (Maverick). *Dasher* wants a call sign and a wingman role (becomes **Tinsel**). *Rudolph* runs the control tower and the nose is the runway light (his "safety light" vs Dasher's "showing off" feud stays). *Santa* calls in air support (the booth-lockout plot) and *Mrs. Claus* gets flown in by Blitzen. Every payoff stands alone, so it still works if a seed was missed.

**Chance each beat is heard** (proposed order, first bingo 75 to 90 min, straight-through landings from the sims): spots 2, 6, 8 and the Kelly stinger always; spot 10 (about 1:05) and 11 (about 1:11) always; spot 12 (about 1:17) about 85%; the three bingo lines every night.

| # | Beat | Where | When | What it plants or pays off |
|---|---|---|---|---|
| R0 | "Ladies, gentlemen, and reindeer..." | Spot 1 (Jeff's words, untouched) | 0:05 | The hook: spot 2 calls back to it. |
| R1 | **SEED: Reindeer Flight School is in session** | Spot 2 | about 0:10 to 0:12 | Blitzen first to sign up, Dasher wants a call sign, Rudolph runs the tower. |
| R2 | The tower, nose on, runway lit | Run Run Rudolph stinger (Kelly Clarkson) | about 0:14 | Rudolph = tower, reinforced on a song that always plays. |
| R3 | Day-one report, the Top Gun trophy, the squint | Spot 6 | about 0:36 to 0:40 | The feud, Blitzen's obsession, call signs "later tonight". |
| R4 | Paper airplane flight test (lift 10/10, landing in the cocoa) | Spot 8 | about 0:50 | Santa's memo becomes Flight School homework; cocoa seeds the encore. |
| R5 | **Full Maverick**: jacket, aviators, a self-given call sign, wingman denied | Spot 10 | about 1:05 | Pays off R1 and R3. |
| R6 | Mrs. Claus gets flown in by Blitzen | Spot 11 lead-in | about 1:11 | Ties the reindeer to the crowbar plot. |
| R7 | **The flyby**: "Negative, Blitzen. The pattern is full." Dasher becomes Tinsel | Spot 12 | about 1:17 (about 85%) | Pays off Dasher's call-sign thread. |
| R8 | Afterburners, "next stop: the danger zone" | 1st-bingo line | first bingo | The reindeer line is the ramp into the high-energy final segment. |
| R9 | Buzzes the roof anyway; Dasher/Tinsel can't find his helmet | 2nd-bingo line | second bingo | Standalone "negative / pattern is full" so it lands even if spot 12 missed. |
| R10 | **Cleared to land. Top of the class, by a nose** (Rudolph's nose, "a safety light") | 3rd-bingo / game-over line | third bingo | Closes the arc and the Rudolph feud in one joke, then hands off to awards and the sign-off. |
| R11 | Holding pattern; victory lap eleven, "negative" | OT1 and OT3 | overtime only | The tower asks him to land, and he doesn't. |

### The reindeer spots as drafted (FULL versions, v2 markup)

**Spot 2 · Santa's back, rule two (and the Flight School SEED)** (476 billed / 432 spoken / 2 breaks / ~28 s)

> Santa's back, jiggling the doorknob. <break time="0.3s" /> Can't hear you, big guy! He wants Silent Night. DENIED! Elf Code, rule two: a Christmas mix doesn't rise and fall, it's all sleigh. <break time="0.4s" /> And to the reindeer I greeted earlier: yes, I saw you wave. Reindeer Flight School is officially in session. Blitzen signed up first. Dasher signed up second, and he's already asking for a call sign. Rudolph is running the tower, nose on, runway lit. Crank it UP!

**Spot 6 · Reindeer update (Flight School, day one)** (405 billed / 361 spoken / 2 breaks / ~24 s)

> Reindeer Flight School, day one report. <break time="0.4s" /> Rudolph is running the tower, and he says his nose is a safety light. Dasher says it's showing OFF. Blitzen? Blitzen only wants the Top Gun trophy, and he's been practicing his squint in the mirror. <break time="0.4s" /> Call signs get handed out later tonight. I say keep your bingo cards handy and your eyes on the road. Elf King, back soon!

**Spot 8 · Silent Night memo (paper airplane)** (301 billed / 257 spoken / 2 breaks / ~17 s)

> Santa slid a Silent Night memo under the door. <break time="0.3s" /> Elf Code, rule forty-seven: fold it into a paper airplane. Blitzen took it up for a test flight. Great lift. Terrible landing. Straight into Santa's cocoa. <break time="0.4s" /> Ten out of ten. All sleigh! Spinning the next one now!

**Spot 10 · Tower, we have a problem (Blitzen goes Maverick)** (372 billed / 328 spoken / 2 breaks / ~21 s)

> Tower, we have a problem. <break time="0.4s" /> The big guy called in air support, and Blitzen has gone FULL Maverick. Flight jacket. Aviators. He gave himself a call sign, and Rudolph says that's not how call signs work. Now he's muttering about needing a wingman, and Dasher's hoof is already up. <break time="0.4s" /> Request... DENIED! Eyes on the lights, cards ready!

**Spot 12 · The flyby (Dasher becomes Tinsel)** (350 billed / 284 spoken / 3 breaks / ~19 s)

> Blitzen just radioed the tower for a flyby. <break time="0.3s" /> Negative, Blitzen. The pattern is full. <break time="0.4s" /> He buzzed us anyway. Rattled every window at the North Pole. Rudolph's nose went from red to RED. And Dasher says he's done being Dasher. He wants a call sign. <break time="0.4s" /> Fine... you're Tinsel. Cards up, people!

**Jump-in · 1st bingo confirmed (plays, then jump to the final segment)** (344 billed / 322 spoken / 1 break / ~20 s)

> We have a BINGO! Last I checked, {first_team} grabbed first place, pending North Pole review. <break time="0.4s" /> Mrs. Claus's crowbar just hit the door. Blitzen heard it and lit the afterburners, and the tower has cleared the whole workshop for the final stretch. Next stop: the danger zone. Second and third are wide open. This is NOT over!

**Jump-in · 2nd bingo confirmed** (309 billed / 287 spoken / 1 break / ~18 s)

> Bingo number TWO! Last I checked, {second_team} takes second place, pending North Pole review. <break time="0.4s" /> Blitzen just buzzed the roof. The tower said negative. The pattern is full. He did it anyway. Dasher, sorry, TINSEL, is still looking for his helmet. One podium spot left, and it wants a home!

**Jump-in · 3rd bingo / game over (then the jump to the awards block)** (409 billed / 365 spoken / 2 breaks / ~23 s)

> And that's bingo number THREE! Last I checked, {third_team} rounds out the podium, pending North Pole review. <break time="0.4s" /> That's the game, folks! The tower just cleared Blitzen to land. Flight School grades are in: top of the class, by a nose. Rudolph's nose. He swears it's a safety light. <break time="0.4s" /> And the door is coming down. Stay tuned for awards, photos, and one last announcement.

**Stinger · Run Run Rudolph (Kelly Clarkson, slot 7): the tower beat** (141 billed / 141 spoken / 0 breaks / ~9 s)

> Run Run Rudolph! Kelly Clarkson, one red nose, and one very busy control tower. Runway's lit, Flight School is open. Keep those cards moving!

**OT1 · Bonus round** (275 billed / 253 spoken / 1 break / ~17 s)

> Bonus round! <break time="0.3s" /> The game's running long, which means overtime, time-and-a-half candy canes, and one more... NO to Silent Night. The tower has Blitzen in a holding pattern, and he is NOT thrilled. Elf Code, rule ninety: never leave a party early. Jingle UP!

**OT3 · Breaking news (framed photo, victory laps)** (345 billed / 301 spoken / 2 breaks / ~20 s)

> Breaking news: <break time="0.3s" /> my name on the naughty list is now framed and hanging in the lobby. <break time="0.4s" /> Honestly? Great photo. Blitzen is on victory lap number eleven. The tower asked him to land. He said... negative. Dasher, sorry, TINSEL, is holding his wing. Silent Night is still not happening. This night is NOT done!

Also in the arc: spot 11 lead-in, 
> Mrs. Claus is on her way. Blitzen flew her in. Santa stopped knocking. That is SO much worse.


---

## Part 1: delivery pass on every line

Each entry: where it plays, the intended emotion, the marked-up text, and the diff against the current words. **Words are unchanged in every Part 1 line** (checked by script: lowercase word list, punctuation and break tags ignored, identical to the current text). Locked texts (spot 1, sign-off, encore) show an inline diff: ~~struck~~ is removed, **bold** is added, ⟦0.3s⟧ is a break tag.


### Opener (Jeff's text; punctuation, breaks and emphasis only)

**Spot 1 · Welcome (takeover)**
- Plays: duck over Cole, then Faith Noel intro. Settings: stability 0.35-0.45, similarity 0.75, style 0, boost on, speed 1.0.
- Emotion and arc: Winded and scrambling on the mic check, a beat to settle, swagger builds to a full-throated DJ ELF KING, then a held breath before NOW.
- Current: 677 billed / 633 spoken / 2 breaks / ~46 s
- Marked: 723 billed / 635 spoken / 4 breaks / ~46 s

Current words:

> Whew!... okay... am I on? Check-one-two. Check-check. I think I'm live! Hello North Pole! Ladies, gentlemen, and reindeer... Santa stepped out for a bathroom break, so I slipped into the booth and locked the door. Santa has been more ho-hum than ho-ho lately and ain't nobody got time for that. <break time="0.4s" /> DJ ELF KING IS ON THE AIR! Hmm... now let's see what's on the board here... <break time="0.4s" /> I see we have some bingo players out there! Santa couldn't find his reading glasses anyway, so I'll take better care of you. We're gonna add some spice to your cider tonight! So BUCKLE UP. Elf Code, rule number one: the party starts when I say. And I say... NOW!

Marked (Part 1):

> Whew!... okay... am I on? Check-one-two. Check-check. <break time="0.3s" /> I think I'm live! Hello, North Pole! Ladies, gentlemen, and reindeer... Santa stepped out for a bathroom break, so I slipped into the booth and locked the door. Santa has been more ho-hum than ho-ho lately, and ain't nobody got time for that. <break time="0.5s" /> DJ ELF KING IS ON THE AIR! Hmm... now let's see what's on the board here... <break time="0.4s" /> I see we have some bingo players out there! Santa couldn't find his reading glasses anyway, so I'll take better care of you. We're gonna add some spice to your cider tonight! So BUCKLE UP! Elf Code, rule number one: the party starts when I say. <break time="0.5s" /> And I say... NOW!

Diff (words identical: yes):

> Whew!... okay... am I on? Check-one-two. Check-check. **⟦0.3s⟧** I think I'm live! ~~Hello~~ **Hello,** North Pole! Ladies, gentlemen, and reindeer... Santa stepped out for a bathroom break, so I slipped into the booth and locked the door. Santa has been more ho-hum than ho-ho ~~lately~~ **lately,** and ain't nobody got time for that. ~~⟦0.4s⟧~~ **⟦0.5s⟧** DJ ELF KING IS ON THE AIR! Hmm... now let's see what's on the board here... ⟦0.4s⟧ I see we have some bingo players out there! Santa couldn't find his reading glasses anyway, so I'll take better care of you. We're gonna add some spice to your cider tonight! So BUCKLE ~~UP.~~ **UP!** Elf Code, rule number one: the party starts when I say. **⟦0.5s⟧** And I say... NOW!

Notes on spot 1: four breaks now (was two) in about 116 words, well under the sign-off's density. The 0.5 s break before "DJ ELF KING" and the one before "And I say... NOW!" are both natural sentence boundaries, so the mid-clip skip (23 s before the end) can still land on a clean boundary; the helper measures the real clip duration anyway. I did not change any of your caps.


### Timeline spots, canned (ducked)

**Spot 2 · Santa's back, rule two (and the Flight School SEED)**
- Plays: duck. Settings: stability 0.35-0.45, similarity 0.75, style 0, boost on, speed 1.0.
- Emotion and arc: Smooth booth swagger (intensity 3); playful taunt through the door; the last beat is a new, brisk planted gag: Reindeer Flight School.
- Current: 181 billed / 181 spoken / 0 breaks / ~11 s
- Marked: 203 billed / 181 spoken / 1 break / ~12 s

Current words:

> Santa's back, jiggling the doorknob. Can't hear you, big guy! He wants Silent Night. Denied! Elf Code, rule two: a Christmas mix doesn't rise and fall, it's all sleigh. Crank it up!

Marked (Part 1):

> Santa's back, jiggling the doorknob. <break time="0.3s" /> Can't hear you, big guy! He wants Silent Night. DENIED! Elf Code, rule two: a Christmas mix doesn't rise and fall, it's all sleigh. Crank it UP!

**Spot 4 · Door code (phase two)**
- Plays: duck. Settings: stability 0.35-0.45, similarity 0.75, style 0, boost on, speed 1.0.
- Emotion and arc: Gleeful scheming (intensity 5); mock-pity for Santa at the keypad, then a hard 'coming in hot' button.
- Current: 152 billed / 152 spoken / 0 breaks / ~9 s
- Marked: 202 billed / 158 spoken / 2 breaks / ~11 s

Current words:

> Operation Elf Takeover, phase two: I changed the booth door code. Santa's out there typing one, two, three, four. Rookie move. Next song, coming in hot!

Marked (Part 1):

> Operation Elf Takeover, phase two: <break time="0.3s" /> I changed the booth door code. Santa's out there typing one... two... three... four. <break time="0.4s" /> Rookie move. Next song, coming in HOT!

**Spot 6 · Reindeer update (Flight School, day one)**
- Plays: duck. Settings: stability 0.35-0.45, similarity 0.75, style 0, boost on, speed 1.0.
- Emotion and arc: Mock-serious field reporter; the feud (safety light vs showing off) is the setup, the squint is the punchline; ends on a promise (call signs later tonight).
- Current: 175 billed / 175 spoken / 0 breaks / ~12 s
- Marked: 222 billed / 178 spoken / 2 breaks / ~13 s

Current words:

> Reindeer drama update: Rudolph says his nose is a safety light, Dasher says it's showing off. I say keep your bingo cards handy and your eyes on the road. Elf King, back soon!

Marked (Part 1):

> Reindeer drama update! <break time="0.3s" /> Rudolph says his nose is a safety light. Dasher says it's showing OFF. <break time="0.4s" /> I say keep your bingo cards handy... and your eyes on the road. Elf King, back soon!

Diff (words identical: yes):

> Reindeer drama ~~update:~~ **update! ⟦0.3s⟧** Rudolph says his nose is a safety ~~light,~~ **light.** Dasher says it's showing ~~off.~~ **OFF. ⟦0.4s⟧** I say keep your bingo cards ~~handy~~ **handy...** and your eyes on the road. Elf King, back soon!

**Spot 8 · Silent Night memo (paper airplane)**
- Plays: duck. Settings: stability 0.35-0.45, similarity 0.75, style 0, boost on, speed 1.0.
- Emotion and arc: Brisk, delighted mischief (intensity 7); the airplane's flight-test is a mini story with a punchline in the cocoa.
- Current: 183 billed / 183 spoken / 0 breaks / ~12 s
- Marked: 227 billed / 183 spoken / 2 breaks / ~13 s

Current words:

> Santa slid a Silent Night memo under the door. Elf Code, rule forty-seven: fold it into a paper airplane. Bonus points if it lands in his cocoa. All sleigh! Spinning the next one now!

Marked (Part 1):

> Santa slid a Silent Night memo under the door. <break time="0.3s" /> Elf Code, rule forty-seven: fold it into a paper airplane. <break time="0.4s" /> Bonus points if it lands in his COCOA. All sleigh! Spinning the next one now!

**Spot 10 · Tower, we have a problem (Blitzen goes Maverick)**
- Plays: duck. Settings: stability 0.35-0.45, similarity 0.75, style 0, boost on, speed 1.0.
- Emotion and arc: Radio-tower urgency (intensity 8); deadpan list of Blitzen's gear, a held beat, then a barked 'DENIED'.
- Current: 205 billed / 205 spoken / 0 breaks / ~12 s
- Marked: 252 billed / 208 spoken / 2 breaks / ~13 s

Current words:

> Tower, we have a problem. The big guy called in air support, and Blitzen has gone full Maverick. Flight jacket, aviators, muttering about needing a wingman. Request denied! Eyes on the lights, cards ready!

Marked (Part 1):

> Tower, we have a problem. <break time="0.4s" /> The big guy called in air support, and Blitzen has gone full Maverick. Flight jacket. Aviators. Muttering about needing a wingman. <break time="0.3s" /> Request... DENIED! Eyes on the lights, cards ready!

Diff (words identical: yes):

> Tower, we have a problem. **⟦0.4s⟧** The big guy called in air support, and Blitzen has gone full Maverick. Flight ~~jacket, aviators, muttering~~ **jacket. Aviators. Muttering** about needing a wingman. ~~Request denied!~~ **⟦0.3s⟧ Request... DENIED!** Eyes on the lights, cards ready!

**Spot 12 · The flyby (Dasher becomes Tinsel)**
- Plays: duck. Settings: stability 0.35-0.45, similarity 0.75, style 0, boost on, speed 1.0.
- Emotion and arc: Peak mischief (intensity 9): a flat tower-radio 'Negative', the buzz as chaos, Dasher's call sign as a grudging gift.
- Current: 177 billed / 177 spoken / 0 breaks / ~11 s
- Marked: 245 billed / 179 spoken / 3 breaks / ~12 s

Current words:

> Blitzen just radioed the tower for a flyby. Negative, Blitzen, the pattern is full. He buzzed us anyway, and now Dasher wants a call sign. Fine, you're Tinsel. Cards up, people!

Marked (Part 1):

> Blitzen just radioed the tower for a flyby. <break time="0.3s" /> Negative, Blitzen. The pattern is full. <break time="0.4s" /> He buzzed us anyway, and now Dasher wants a call sign. <break time="0.3s" /> Fine... you're Tinsel. Cards up, people!

Diff (words identical: yes):

> Blitzen just radioed the tower for a flyby. **⟦0.3s⟧** Negative, ~~Blitzen, the~~ **Blitzen. The** pattern is full. **⟦0.4s⟧** He buzzed us anyway, and now Dasher wants a call sign. ~~Fine,~~ **⟦0.3s⟧ Fine...** you're Tinsel. Cards up, people!


### Fake Silent Night bit (Jeff's wording; markup only)

**SN-A · Silent Night, reluctant cave**
- Plays: duck over Cole's Silent Night, first 8 to 10 s. Settings: stability 0.50-0.60, similarity 0.75, style 0, boost on, speed 1.0.
- Emotion and arc: Eye-roll surrender, dry and low-energy; no exclamation marks (guide); the pause before 'spinning' is the sigh.
- Current: 71 billed / 71 spoken / 0 breaks / ~5 s
- Marked: 96 billed / 74 spoken / 1 break / ~6 s

Current words:

> OK big guy, if you're gonna cry about it... spinning your Silent Night.

Marked (Part 1):

> OK, big guy... if you're gonna cry about it... <break time="0.4s" /> spinning your Silent Night.

Diff (words identical: yes):

> ~~OK~~ **OK,** big ~~guy,~~ **guy...** if you're gonna cry about it... **⟦0.4s⟧** spinning your Silent Night.

**SN-B · Silent Night, the take-back**
- Plays: duck over Silent Night from about 16.5 s; skip to Relient K near the end. Settings: stability 0.35-0.45, several takes; similarity 0.75, style 0, boost on, speed 1.0.
- Emotion and arc: Panic-shuffle at top speed, no slowing until the last grin on 'appropriate'; Jeff's words, so only a light WATCH stress and one 0.3 s beat.
- Current: 152 billed / 152 spoken / 0 breaks / ~10 s
- Marked: 176 billed / 154 spoken / 1 break / ~11 s

Current words:

> Nope! Can't do it! Not on my watch! Elf rules prevail! It's all rise, old man! And since I'm already on the naughty list, this number seems appropriate.

Marked (Part 1):

> Nope! Can't do it! Not on my WATCH! Elf rules prevail! It's all rise, old man! <break time="0.3s" /> And since I'm already on the naughty list... this number seems appropriate.

Diff (words identical: yes):

> Nope! Can't do it! Not on my ~~watch!~~ **WATCH!** Elf rules prevail! It's all rise, old man! **⟦0.3s⟧** And since I'm already on the naughty ~~list,~~ **list...** this number seems appropriate.

Note on SN-B: the skip lands about 1.5 s before the clip ends, using the measured clip duration, so the extra 0.3 s break only shifts timing, not the mechanism.


### Overtime

**OT1 · Bonus round**
- Plays: duck. Settings: stability 0.35-0.45, similarity 0.75, style 0, boost on, speed 1.0.
- Emotion and arc: Cheerful stubbornness at full boil (intensity 10); the 'NO' to Silent Night is a gleeful callback.
- Current: 184 billed / 184 spoken / 0 breaks / ~12 s
- Marked: 207 billed / 185 spoken / 1 break / ~12 s

Current words:

> Bonus round! The game's running long, which means overtime, time-and-a-half candy canes, and one more 'no' to Silent Night. Elf Code, rule ninety: never leave a party early. Jingle up!

Marked (Part 1):

> Bonus round! <break time="0.3s" /> The game's running long, which means overtime, time-and-a-half candy canes, and one more... NO to Silent Night. Elf Code, rule ninety: never leave a party early. Jingle UP!

**OT3 · Breaking news (framed photo, victory laps)**
- Plays: duck. Settings: stability 0.35-0.45, similarity 0.75, style 0, boost on, speed 1.0.
- Emotion and arc: Anchor-desk 'breaking news' voice, proud of the scandal; Blitzen's lap is the running gag; ends on defiance.
- Current: 198 billed / 198 spoken / 0 breaks / ~12 s
- Marked: 245 billed / 201 spoken / 2 breaks / ~13 s

Current words:

> Breaking news: my name on the naughty list is now framed and hanging in the lobby. Honestly? Great photo. Blitzen is flying victory laps. Silent Night is still not happening. This night is not done!

Marked (Part 1):

> Breaking news: <break time="0.3s" /> my name on the naughty list is now framed and hanging in the lobby. <break time="0.4s" /> Honestly? Great photo. Blitzen is flying victory laps. Silent Night is still... not happening. This night is NOT done!


### Sincere sign-off (LOCKED)

**Sincere sign-off (LOCKED: Jeff's mash-up)**
- Plays: pause over the goodbye bed (Garrels's Silent Night paused at start). Settings: stability 0.50-0.60, similarity 0.75, style 0, boost on, speed 1.0.
- Emotion and arc: Deflated and honest, glimmers of humbled bravado (only 'all FIRE' stays proud), warm to the families, small on 'Even me', a quiet hand-off, one last wink on 'for now'.
- Current: 647 billed / 471 spoken / 8 breaks / ~37 s
- Marked: 628 billed / 474 spoken / 7 breaks / ~37 s

Current words:

> Well. <break time="0.6s" /> Turns out you can't stay in the booth forever. Believe me, I checked. <break time="0.5s" /> Santa, I'm sorry. <break time="0.4s" /> Not for the music though. That was all fire, and I stand by every banger. But I didn't have to lock the door. <break time="0.5s" /> Families, last I checked, we've got our podium, and every one of you drove like a legend tonight. <break time="0.4s" /> Elf Code, final rule: even legends know when to step aside. <break time="0.5s" /> This next song is bigger than any DJ. Even me. <break time="0.6s" /> Santa... this Silent Night is yours. <break time="0.5s" /> Elf King, out... for now.

Marked (Part 1):

> Well. <break time="0.7s" /> Turns out you can't stay in the booth forever. Believe me, I checked. <break time="0.5s" /> Santa... I'm sorry. <break time="0.5s" /> Not for the music, though. That was all FIRE, and I stand by every banger. But I didn't have to lock the door. <break time="0.6s" /> Families, last I checked, we've got our podium, and every one of you drove like a legend tonight. Elf Code, final rule: even legends know when to step aside. <break time="0.5s" /> This next song is bigger than any DJ. Even me. <break time="0.7s" /> Santa... this Silent Night is yours. <break time="0.6s" /> Elf King, out... for now.

Diff (words identical: yes):

> Well. ~~⟦0.6s⟧~~ **⟦0.7s⟧** Turns out you can't stay in the booth forever. Believe me, I checked. ⟦0.5s⟧ ~~Santa,~~ **Santa...** I'm sorry. ~~⟦0.4s⟧~~ **⟦0.5s⟧** Not for the ~~music~~ **music,** though. That was all ~~fire,~~ **FIRE,** and I stand by every banger. But I didn't have to lock the door. ~~⟦0.5s⟧~~ **⟦0.6s⟧** Families, last I checked, we've got our podium, and every one of you drove like a legend tonight. ~~⟦0.4s⟧~~ Elf Code, final rule: even legends know when to step aside. ⟦0.5s⟧ This next song is bigger than any DJ. Even me. ~~⟦0.6s⟧~~ **⟦0.7s⟧** Santa... this Silent Night is yours. ~~⟦0.5s⟧~~ **⟦0.6s⟧** Elf King, out... for now.

Notes on the sign-off: it still has the same 90 words. Breaks go from 8 to 7: the 0.4 s after "drove like a legend tonight" is dropped (it was one of the two 0.4 s breaks you had already marked as droppable if the take rushes). The other seven are 0.1 s longer where the line is heaviest ("Well.", "Santa... I'm sorry.", "the door", "Even me.", "yours."), which slows the read without extra tags. "Santa, I'm sorry" becomes "Santa... I'm sorry" (humble, not slick), "though" gets its comma, and **FIRE** is the one proud word: the "glimmer of humbled bravado". Everything else is flat on purpose. With the punctuation, spoken length reads 474 against your 471 words-only count; the words are identical.


### Easter-egg encore (LOCKED, variant 3)

**Easter-egg encore (LOCKED: variant 3)**
- Plays: over the bed only if Apple Music is stopped; Apple Music stays stopped. Settings: stability 0.35-0.45, similarity 0.75, style 0, boost on, speed 1.0.
- Emotion and arc: A sheepish 'is this thing on?' that snaps back to full swagger by 'Surprise!'; the claim is delivered with a smirk; the button is the old Elf King.
- Current: 238 billed / 216 spoken / 1 break / ~15 s
- Marked: 263 billed / 219 spoken / 2 breaks / ~15 s

Current words:

> Hello? Is this thing still on? <break time="0.4s" /> Surprise. I hid behind the cocoa machine. One last hello from the greatest DJ the North Pole has ever had, pending North Pole review of that claim. The Elf King will return. Jingle out!

Marked (Part 1):

> Hello?... Is this thing still on? <break time="0.5s" /> Surprise! I hid behind the cocoa machine. One last hello from the greatest DJ the North Pole has ever had, pending North Pole review of that claim. <break time="0.4s" /> The Elf King will return. Jingle OUT!

Diff (words identical: yes):

> ~~Hello?~~ **Hello?...** Is this thing still on? ~~⟦0.4s⟧ Surprise.~~ **⟦0.5s⟧ Surprise!** I hid behind the cocoa machine. One last hello from the greatest DJ the North Pole has ever had, pending North Pole review of that claim. **⟦0.4s⟧** The Elf King will return. Jingle ~~out!~~ **OUT!**


### Song stingers

**Stinger · Jingle Bell Rock (Deep House, slot 35)**
- Plays: duck over the intro. Settings: stability 0.35-0.45, similarity 0.75, style 0, boost on, speed 1.0.
- Emotion and arc: One breath, a lean-in on 'only goes UP'.
- Current: 104 billed / 104 spoken / 0 breaks / ~7 s
- Marked: 126 billed / 104 spoken / 1 break / ~7 s

Current words:

> Jingle Bell Rock, and the night just leaned on the gas. Don't sit down, families, this mix only goes up!

Marked (Part 1):

> Jingle Bell Rock, and the night just leaned on the gas. Don't sit down, families. <break time="0.3s" /> This mix only goes UP!

**Stinger · You're a Mean One, Mr. Grinch (trap, slot 20)**
- Plays: duck over the intro. Settings: stability 0.35-0.45, similarity 0.75, style 0, boost on, speed 1.0.
- Emotion and arc: A sly pause after the title, then smug confidence.
- Current: 106 billed / 106 spoken / 0 breaks / ~7 s
- Marked: 108 billed / 108 spoken / 0 breaks / ~7 s

Current words:

> You're a Mean One, Mr. Grinch, but even he can't flatten this mix. Rule two: it's all sleigh. Cards ready!

Marked (Part 1):

> You're a Mean One, Mr. Grinch... but even HE can't flatten this mix. Rule two: it's all sleigh. Cards ready!

**Stinger · Run Run Rudolph (Kelly Clarkson, slot 7): the tower beat**
- Plays: duck over the intro. Settings: stability 0.35-0.45, similarity 0.75, style 0, boost on, speed 1.0.
- Emotion and arc: Upbeat; v4.5 rewording, then (new text) plants Rudolph-as-tower for later callbacks.
- Current: 100 billed / 100 spoken / 0 breaks / ~7 s
- Marked: 100 billed / 100 spoken / 0 breaks / ~7 s

Current words:

> Run Run Rudolph! Kelly Clarkson, a red nose, and a mix that does not coast. Keep those cards moving!

Marked (Part 1):

> Run Run Rudolph! Kelly Clarkson, a red nose, and a mix that does NOT coast. Keep those cards moving!

**Stinger · Santa Claus Is Comin' to Town (Bieber, slot 24)**
- Plays: duck over the intro. Settings: stability 0.35-0.45, similarity 0.75, style 0, boost on, speed 1.0.
- Emotion and arc: Stage-whisper dread under the grin (the real Santa is outside).
- Current: 118 billed / 118 spoken / 0 breaks / ~8 s
- Marked: 142 billed / 120 spoken / 1 break / ~8 s

Current words:

> Justin Bieber, Santa Claus Is Comin' to Town, and the real Santa is still in the hallway. Dance, don't open that door!

Marked (Part 1):

> Justin Bieber, Santa Claus Is Comin' to Town... and the REAL Santa is still in the hallway. <break time="0.3s" /> Dance. Don't open that door!

**Stinger · All I Want for Christmas Is You (Bieber & Mariah, slot 14)**
- Plays: duck over the intro. Settings: stability 0.35-0.45, similarity 0.75, style 0, boost on, speed 1.0.
- Emotion and arc: Big-room hype.
- Current: 125 billed / 125 spoken / 0 breaks / ~8 s
- Marked: 125 billed / 125 spoken / 0 breaks / ~8 s

Current words:

> Here's one that really slaps! Bieber and Mariah, All I Want for Christmas Is You. Full podium, and this mix never comes down!

Marked (Part 1):

> Here's one that really SLAPS! Bieber and Mariah, All I Want for Christmas Is You. Full podium, and this mix never comes down!

**Stinger · Feliz Navidad (PARKED, dropped from the night)**
- Plays: n/a. Settings: stability 0.35-0.45, similarity 0.75, style 0, boost on, speed 1.0.
- Emotion and arc: Parked. Marked in case Jeff restores it.
- Current: 96 billed / 96 spoken / 0 breaks / ~7 s
- Marked: 118 billed / 96 spoken / 1 break / ~7 s

Current words:

> Feliz Navidad! Joy in any language, and a little more height in the mix. Sing it if you know it!

Marked (Part 1):

> Feliz Navidad! Joy in any language, and a little more HEIGHT in the mix. <break time="0.3s" /> Sing it if you know it!

Stinger wording is the v4.5 wording (Kelly, Bieber, Mariah-duet rewords), since those artists are in the current playlist.


### Live boards: lead-ins and outros

Assembly for a live board: `lead-in` + `<break time="0.4s" />` + `middle` + `outro` (outro dropped if the sample line runs past 220 characters). The one break is the "look at the board" beat; no other breaks, so live clips stay stable. Placeholders (`{team}` etc.) are left unmarked so names are never emphasised or twisted.

| Spot | Current lead-in | Marked lead-in | Outro |
|---|---|---|---|
| Spot 3 | Santa's still knocking, and he says locking him out is a naughty-list offense. Fake news! | Santa's still knocking, and he says locking him out is a naughty-list offense. Fake NEWS! | Jingle up! → Jingle UP! |
| Spot 5 | Naughty list update: Santa made it official. I'm on it. In pencil. Pencil erases! | Naughty list update: Santa made it official. I'm on it... in pencil. Pencil ERASES! | Back to it! → Back to it! |
| Spot 7 | Santa called Mrs. Claus about Silent Night. Not worried. Mildly worried. | Santa called Mrs. Claus about Silent Night. Not worried. Mildly... worried. | Music, quick! → Music, quick! |
| Spot 9 | Naughty list: pencil to pen. Rude. Accurate. Santa's eyeing my playlist. | Naughty list: pencil to PEN. Rude. Accurate. Santa's eyeing my playlist. | Jingle up! → Jingle UP! |
| Spot 11 | Mrs. Claus is on her way. Santa stopped knocking. That is so much worse. | Mrs. Claus is on her way. Santa stopped knocking. That is SO much worse. | Music, fast! → Music, FAST! |
| Spot 13 | Naughty list: laminated. Heavy boots in the hallway. Getting closer. I'm fine, totally fine. This booth is my fortress. | Naughty list: laminated. Heavy boots in the hallway. Getting closer. I'm fine. Totally fine. This booth is my FORTRESS. | Stay sharp! → Stay sharp! |
| Spot 14 | She's here. Oh, she's staring at me with her angry eyes, and she has a... crowbar! If you need me, I'll be under the console. Tell my shoes I loved them! | She's here. Oh, she's staring at me with her angry eyes, and she has a... CROWBAR! If you need me, I'll be under the console. Tell my shoes I loved them! | Hit it! → Hit it! |
| OT2 | Overtime! I barricaded the door with Santa's record collection. She went back for a bigger crowbar. | Overtime! I barricaded the door with Santa's record collection. She went back for a BIGGER crowbar. | Keep going! → Keep going! |
| OT4 | Operation Elf Takeover, phase nine: stall till the podium's full. All sleigh! | Operation Elf Takeover, phase nine: stall till the podium's full. All SLEIGH! | Jingle on! → Jingle ON! |


### Live boards: middles

**Act 1 · early, chill (spots 3, 5)**

| Template | Marked | Intended delivery |
|---|---|---|
| A1-1 First / early update | Last I checked, {leader_team} leads with {leader_marked}. {open_spots} still up for grabs. I smell competition... smells like cookies. | Settled, curious, a smile on the cookie line. |
| A1-2 Tight race (a) | Last I checked, {leader_team} has {leader_marked}, and {runner_up} is {gap} back. {open_spots} still up for grabs. Drama! | Cool-voiced report, relish on 'Drama'. |
| A1-3 Tight race (b) | Last I checked, {leader_team} and {runner_up} are {gap} apart. {open_spots} still up for grabs. I LOVE it here. | Delighted spectator. |
| A1-4 Runaway leader | Last I checked, {leader_team} is way out front with {leader_marked}. {open_spots} still up for grabs. Pending North Pole review! | Impressed, official-sounding. |
| A1-5 Tie | Last I checked, {tied_teams} are tied at {tied_marked}. {open_spots} still open. Elf Code, rule nine: a tie is double the awesome. | Solemn rule-reading, then a wink. |
| A1-6 Close to bingo | Last I checked, {close_team} is {needed_to_win} from bingo! {open_spots} still up for grabs. No celebrating YET! | Rising tension, a scolding grin. |
| A1-7 Big mover (add-on) | Big mover: {big_mover} just jumped {big_mover_gain} squares. That's not a comeback — that's a sequel. | Movie-trailer voice on 'sequel'. |

**Act 2 · build (spots 7, 9)**

| Template | Marked | Intended delivery |
|---|---|---|
| A2-1 Leader | Last I checked, {leader_team} has {leader_marked}. {open_spots} still up for grabs. The mix is rising... and so is this race! | Building momentum, a lift on 'rising'. |
| A2-2 Close to bingo | Last I checked, {close_team} is {needed_to_win} from bingo! {open_spots} still up for grabs. Heat's going UP! | Quickening pace. |
| A2-3 Runaway | Last I checked, {leader_team} is way out front with {leader_marked}. {open_spots} still up for grabs. Pending North Pole review — and the heat is ON! | Official, then a spike of energy. |

**Act 3 · boil, frantic sportscaster (spots 11, 13, 14, OT2, OT4)**

| Template | Marked | Intended delivery |
|---|---|---|
| A3-1 Leader + runner-up | Last I checked, {leader_team} has {leader_marked}, and {runner_up} is {gap} back! {open_spots} still up for grabs! Roof's SHAKING! | Frantic sportscaster, still articulate. |
| A3-2 Close to bingo | Last I checked, {close_team} is {needed_to_win} from bingo! {open_spots} still up for grabs! Cards up — do NOT blink! | Breathless warning. |
| A3-3 Code red | CODE RED! Last I checked, {close_team} needs just {needed_to_win}. {open_spots} still up for grabs! I can hear her boots! | Alarm bell, then fear-giggle. |
| A3-4 Runaway | Last I checked, {leader_team} is way out front with {leader_marked}. {open_spots} still up for grabs. Pending North Pole review — and the workshop is ROARING! | Arena announcer. |
| A3-5 Tie | Last I checked, {tied_teams} are tied at {tied_marked}. {open_spots} still open. Elf Code, rule nine: a tie is double the awesome. Somebody BREAK this! | Tension, then a plea. |
| A3-6 Big mover (add-on) | Big mover: {big_mover} just jumped {big_mover_gain} squares! That's a LAUNCH — not a comeback! | Rocket-countdown energy. |


### Podium jump-ins (live, pause over the update bed)

**Jump-in · Bingo claimed, not yet verified**
- Plays: pause + update bed. Settings: stability 0.45-0.50, similarity 0.75, style 0, boost on, speed 1.0.
- Emotion and arc: Urgent but warm: hold the room still; the last line is the reassurance.
- Current: 159 billed / 159 spoken / 0 breaks / ~8 s
- Marked: 181 billed / 159 spoken / 1 break / ~9 s

Current words:

> Hold everything! {claim_team} is calling bingo! The elves are checking the card right now. Keep playing, everybody. Nothing's official until North Pole review!

Marked (Part 1):

> HOLD everything! {claim_team} is calling bingo! <break time="0.3s" /> The elves are checking the card right now. Keep playing, everybody. Nothing's official until North Pole review!

**Jump-in · 1st bingo confirmed (plays, then jump to the final segment)**
- Plays: pause + update bed, then muted skip-burst to AFROPIANO Last Christmas. Settings: stability 0.45-0.50, similarity 0.75, style 0, boost on, speed 1.0.
- Emotion and arc: Victory shout, then the story hits the throttle (crowbar, afterburners); it is the ramp into the high-energy final segment and also covers the muted skip-burst.
- Current: 170 billed / 170 spoken / 0 breaks / ~11 s
- Marked: 192 billed / 170 spoken / 1 break / ~11 s

Current words:

> We have a bingo! Last I checked, {first_team} grabbed first place, pending North Pole review. Crowbar just hit the door! Second and third are wide open. This is not over!

Marked (Part 1):

> We have a BINGO! Last I checked, {first_team} grabbed first place, pending North Pole review. <break time="0.3s" /> Crowbar just hit the door! Second and third are wide open. This is NOT over!

**Jump-in · 1st bingo, alternate line (rule twelve)**
- Plays: pause + update bed. Settings: stability 0.45-0.50, similarity 0.75, style 0, boost on, speed 1.0.
- Emotion and arc: Alternate. Clean, proud, one number rule.
- Current: 158 billed / 158 spoken / 0 breaks / ~10 s
- Marked: 180 billed / 158 spoken / 1 break / ~10 s

Current words:

> First bingo of the night goes to {first_team}, pending North Pole review! Elf Code, rule twelve: the podium has three steps. Two are still empty. Go get them!

Marked (Part 1):

> First bingo of the night goes to {first_team}, pending North Pole review! <break time="0.3s" /> Elf Code, rule twelve: the podium has three steps. Two are still empty. Go get them!

**Jump-in · 2nd bingo confirmed**
- Plays: pause + update bed. Settings: stability 0.45-0.50, similarity 0.75, style 0, boost on, speed 1.0.
- Emotion and arc: Rising excitement; the flyby is told as the tower's disbelief; one spot left is the hook.
- Current: 167 billed / 167 spoken / 0 breaks / ~10 s
- Marked: 189 billed / 167 spoken / 1 break / ~10 s

Current words:

> Bingo number two! Last I checked, {second_team} takes second place, pending North Pole review. Blitzen just buzzed the roof! One podium spot left, and it wants a home!

Marked (Part 1):

> Bingo number TWO! Last I checked, {second_team} takes second place, pending North Pole review. <break time="0.3s" /> Blitzen just buzzed the roof! One podium spot left, and it wants a home!

**Jump-in · 2nd bingo, alternate line**
- Plays: pause + update bed. Settings: stability 0.45-0.50, similarity 0.75, style 0, boost on, speed 1.0.
- Emotion and arc: Alternate. The whole workshop losing it.
- Current: 159 billed / 159 spoken / 0 breaks / ~9 s
- Marked: 181 billed / 159 spoken / 1 break / ~9 s

Current words:

> Second place, last I checked, goes to {second_team}, pending North Pole review! One spot left! Crowbar, flyby, laminated list, the whole workshop is losing it!

Marked (Part 1):

> Second place, last I checked, goes to {second_team}, pending North Pole review! <break time="0.3s" /> One spot left! Crowbar. Flyby. Laminated list. The whole workshop is LOSING it!

**Jump-in · 3rd bingo / game over (then the jump to the awards block)**
- Plays: pause + update bed, then jump to Santa Tell Me. Settings: stability 0.45-0.50, similarity 0.75, style 0, boost on, speed 1.0.
- Emotion and arc: Peak, then the exhale: the podium is full, the story lands (Blitzen graduates, door comes down), and the last line hands off to awards and the sign-off.
- Current: 192 billed / 192 spoken / 0 breaks / ~11 s
- Marked: 214 billed / 192 spoken / 1 break / ~11 s

Current words:

> And that's bingo number three! Last I checked, {third_team} rounds out the podium, pending North Pole review. That's the game, folks! The door's coming down. Stay tuned, one last announcement.

Marked (Part 1):

> And that's bingo number THREE! Last I checked, {third_team} rounds out the podium, pending North Pole review. <break time="0.4s" /> That's the game, folks! The door's coming down. Stay tuned, one last announcement.


### Parked lines (spot 15; not in the night)

**Parked · Spot 15 live tease**
- Plays: n/a. Settings: stability 0.45-0.50, similarity 0.75, style 0, boost on, speed 1.0.
- Emotion and arc: Parked. Marked for completeness.
- Current: 163 billed / 163 spoken / 0 breaks / ~9 s
- Marked: 185 billed / 163 spoken / 1 break / ~9 s

Current words:

> Final-ish standings! Last I checked, {first_team} took first, {second_team} second, and {third_team} third. All pending North Pole review, so watch the group chat!

Marked (Part 1):

> Final-ish standings! <break time="0.3s" /> Last I checked, {first_team} took first, {second_team} second, and {third_team} third. All pending North Pole review, so watch the group chat!

**Parked · Spot 15 swagger sign-off**
- Plays: n/a. Settings: stability 0.50-0.60, similarity 0.75, style 0, boost on, speed 1.0.
- Emotion and arc: Parked. Superseded by Jeff's mash-up.
- Current: 211 billed / 211 spoken / 0 breaks / ~14 s
- Marked: 255 billed / 211 spoken / 2 breaks / ~14 s

Current words:

> Mrs. Claus got the door open. Santa has his mic back. The naughty list? Totally worth it. Thanks, families, you were all sleigh. I'm DJ Elf King. Elf Code, final rule: always leave them wanting more. Jingle out!

Marked (Part 1):

> Mrs. Claus got the door open. Santa has his mic back. <break time="0.3s" /> The naughty list? Totally worth it. Thanks, families, you were all sleigh. I'm DJ Elf King. <break time="0.4s" /> Elf Code, final rule: always leave them wanting more. Jingle OUT!


Retired demo clips (`welcome.mp3`, `intro-classic.mp3`, `intro-cookies.mp3`, `evergreen-snowmen.mp3`, `leaderboard-example.mp3`, old `signoff.mp3`) are not in the night and were not marked up.


---

## Part 2: expanded rewrites (old vs lean vs full)

**Why these spots.** They were the ones trimmed or kept short to save credits: spots 2, 4, 6, 8, 10, 12, the Kelly stinger, the 1st/2nd/3rd bingo lines, spot 11's lead-in, OT1, OT3 and the claim line. Spot 6, 10 and 12 were "approved verbatim"; you asked to revisit them, so the old versions are shown for comparison and the old wording is still available (Part 1). Lengths: duck-mode spots ride over a song intro, so about 15 to 30 s is fine; live pause clips run over the update bed (about 38 s fits without looping).

**Standing rules kept.** Live/result lines say "last I checked" and "pending North Pole review"; no jokes at real kids (all gags are about reindeer, Santa, Mrs. Claus and the Elf King); no verbatim Barney catchphrases (the one "It's all rise" is your SN-B line); family-friendly (the crowbar bit stays silly: Mrs. Claus also has cocoa).

**What stays exactly as is:** spot 1, SN-A, SN-B, the sign-off and the encore (words).


#### Spot 2 · Santa's back, rule two (and the Flight School SEED)

*Seeds the arc early and calls back to Jeff's opening 'reindeer' greeting. Rule two stays the headline.*

Old (181 billed / 181 spoken / 0 breaks / ~11 s):

> Santa's back, jiggling the doorknob. Can't hear you, big guy! He wants Silent Night. Denied! Elf Code, rule two: a Christmas mix doesn't rise and fall, it's all sleigh. Crank it up!

Lean (344 billed / 300 spoken / 2 breaks / ~20 s):

> Santa's back, jiggling the doorknob. <break time="0.3s" /> Can't hear you, big guy! He wants Silent Night. DENIED! Elf Code, rule two: a Christmas mix doesn't rise and fall, it's all sleigh. <break time="0.4s" /> And to the reindeer I greeted earlier: Flight School is in session. Blitzen signed up first. Dasher wants a call sign. Crank it UP!

Full (476 billed / 432 spoken / 2 breaks / ~28 s):

> Santa's back, jiggling the doorknob. <break time="0.3s" /> Can't hear you, big guy! He wants Silent Night. DENIED! Elf Code, rule two: a Christmas mix doesn't rise and fall, it's all sleigh. <break time="0.4s" /> And to the reindeer I greeted earlier: yes, I saw you wave. Reindeer Flight School is officially in session. Blitzen signed up first. Dasher signed up second, and he's already asking for a call sign. Rudolph is running the tower, nose on, runway lit. Crank it UP!


#### Spot 4 · Door code (phase two)

*Santa's keypad gets a second beat; lean keeps the Part 1 version.*

Old (152 billed / 152 spoken / 0 breaks / ~9 s):

> Operation Elf Takeover, phase two: I changed the booth door code. Santa's out there typing one, two, three, four. Rookie move. Next song, coming in hot!

Full (274 billed / 208 spoken / 3 breaks / ~14 s):

> Operation Elf Takeover, phase two: <break time="0.3s" /> I changed the booth door code. Santa's out there typing one... two... three... four. <break time="0.4s" /> Rookie move. Now he's typing it backwards. <break time="0.3s" /> Also a rookie move. Next song, coming in HOT!


#### Spot 6 · Reindeer update (Flight School, day one)

*The old clip (`evergreen-rudolph.mp3`, 0 credits) becomes day one of Flight School: keeps the feud and the safety-light joke, adds the Top Gun trophy and the squint, and promises call signs later tonight.*

Old (175 billed / 175 spoken / 0 breaks / ~12 s):

> Reindeer drama update: Rudolph says his nose is a safety light, Dasher says it's showing off. I say keep your bingo cards handy and your eyes on the road. Elf King, back soon!

Lean (282 billed / 260 spoken / 1 break / ~18 s):

> Reindeer Flight School, day one report. <break time="0.4s" /> Rudolph is running the tower, and he says his nose is a safety light. Dasher says it's showing OFF. Blitzen only wants the Top Gun trophy. I say keep your bingo cards handy and your eyes on the road. Elf King, back soon!

Full (405 billed / 361 spoken / 2 breaks / ~24 s):

> Reindeer Flight School, day one report. <break time="0.4s" /> Rudolph is running the tower, and he says his nose is a safety light. Dasher says it's showing OFF. Blitzen? Blitzen only wants the Top Gun trophy, and he's been practicing his squint in the mirror. <break time="0.4s" /> Call signs get handed out later tonight. I say keep your bingo cards handy and your eyes on the road. Elf King, back soon!


#### Spot 8 · Silent Night memo (paper airplane)

*The paper airplane becomes Flight School homework; the cocoa lands for real (and sets up the encore's cocoa machine).*

Old (183 billed / 183 spoken / 0 breaks / ~12 s):

> Santa slid a Silent Night memo under the door. Elf Code, rule forty-seven: fold it into a paper airplane. Bonus points if it lands in his cocoa. All sleigh! Spinning the next one now!

Full (301 billed / 257 spoken / 2 breaks / ~17 s):

> Santa slid a Silent Night memo under the door. <break time="0.3s" /> Elf Code, rule forty-seven: fold it into a paper airplane. Blitzen took it up for a test flight. Great lift. Terrible landing. Straight into Santa's cocoa. <break time="0.4s" /> Ten out of ten. All sleigh! Spinning the next one now!


#### Spot 10 · Tower, we have a problem (Blitzen goes Maverick)

*Pays off the seed (call sign, wingman, tower). The word 'Maverick' and the denial stay.*

Old (205 billed / 205 spoken / 0 breaks / ~12 s):

> Tower, we have a problem. The big guy called in air support, and Blitzen has gone full Maverick. Flight jacket, aviators, muttering about needing a wingman. Request denied! Eyes on the lights, cards ready!

Lean (330 billed / 286 spoken / 2 breaks / ~18 s):

> Tower, we have a problem. <break time="0.4s" /> The big guy called in air support, and Blitzen has gone FULL Maverick. Flight jacket. Aviators. He gave himself a call sign, and Rudolph says that's not how call signs work. Muttering about needing a wingman. <break time="0.3s" /> Request... DENIED! Eyes on the lights, cards ready!

Full (372 billed / 328 spoken / 2 breaks / ~21 s):

> Tower, we have a problem. <break time="0.4s" /> The big guy called in air support, and Blitzen has gone FULL Maverick. Flight jacket. Aviators. He gave himself a call sign, and Rudolph says that's not how call signs work. Now he's muttering about needing a wingman, and Dasher's hoof is already up. <break time="0.4s" /> Request... DENIED! Eyes on the lights, cards ready!


#### Spot 12 · The flyby (Dasher becomes Tinsel)

*The flyby becomes a proper set-piece; Dasher's call sign is now a thread, not a one-off.*

Old (177 billed / 177 spoken / 0 breaks / ~11 s):

> Blitzen just radioed the tower for a flyby. Negative, Blitzen, the pattern is full. He buzzed us anyway, and now Dasher wants a call sign. Fine, you're Tinsel. Cards up, people!

Lean (282 billed / 216 spoken / 3 breaks / ~15 s):

> Blitzen just radioed the tower for a flyby. <break time="0.3s" /> Negative, Blitzen. The pattern is full. <break time="0.4s" /> He buzzed us anyway. Rudolph's nose went from red to RED. And now Dasher wants a call sign. <break time="0.3s" /> Fine... you're Tinsel. Cards up, people!

Full (350 billed / 284 spoken / 3 breaks / ~19 s):

> Blitzen just radioed the tower for a flyby. <break time="0.3s" /> Negative, Blitzen. The pattern is full. <break time="0.4s" /> He buzzed us anyway. Rattled every window at the North Pole. Rudolph's nose went from red to RED. And Dasher says he's done being Dasher. He wants a call sign. <break time="0.4s" /> Fine... you're Tinsel. Cards up, people!


#### Stinger · Run Run Rudolph (Kelly Clarkson, slot 7): the tower beat

*A ducked talk-over on a song that always plays, early: plants Rudolph as the tower.*

Old (100 billed / 100 spoken / 0 breaks / ~7 s):

> Run Run Rudolph! Kelly Clarkson, a red nose, and a mix that does not coast. Keep those cards moving!

Lean (118 billed / 118 spoken / 0 breaks / ~7 s):

> Run Run Rudolph! Kelly Clarkson, one red nose, and one very busy control tower. Runway's lit. Keep those cards moving!

Full (141 billed / 141 spoken / 0 breaks / ~9 s):

> Run Run Rudolph! Kelly Clarkson, one red nose, and one very busy control tower. Runway's lit, Flight School is open. Keep those cards moving!


#### OT1 · Bonus round

*Callback: the holding pattern.*

Old (184 billed / 184 spoken / 0 breaks / ~12 s):

> Bonus round! The game's running long, which means overtime, time-and-a-half candy canes, and one more 'no' to Silent Night. Elf Code, rule ninety: never leave a party early. Jingle up!

Full (275 billed / 253 spoken / 1 break / ~17 s):

> Bonus round! <break time="0.3s" /> The game's running long, which means overtime, time-and-a-half candy canes, and one more... NO to Silent Night. The tower has Blitzen in a holding pattern, and he is NOT thrilled. Elf Code, rule ninety: never leave a party early. Jingle UP!


#### OT3 · Breaking news (framed photo, victory laps)

*Callback: the tower asks him to land, he says 'negative'.*

Old (198 billed / 198 spoken / 0 breaks / ~12 s):

> Breaking news: my name on the naughty list is now framed and hanging in the lobby. Honestly? Great photo. Blitzen is flying victory laps. Silent Night is still not happening. This night is not done!

Lean (294 billed / 250 spoken / 2 breaks / ~17 s):

> Breaking news: <break time="0.3s" /> my name on the naughty list is now framed and hanging in the lobby. <break time="0.4s" /> Honestly? Great photo. Blitzen is on victory lap eleven. The tower asked him to land. He said... negative. Silent Night is still not happening. This night is NOT done!

Full (345 billed / 301 spoken / 2 breaks / ~20 s):

> Breaking news: <break time="0.3s" /> my name on the naughty list is now framed and hanging in the lobby. <break time="0.4s" /> Honestly? Great photo. Blitzen is on victory lap number eleven. The tower asked him to land. He said... negative. Dasher, sorry, TINSEL, is holding his wing. Silent Night is still not happening. This night is NOT done!


#### Jump-in · Bingo claimed, not yet verified

*Optional: Rudolph's blinking nose as the tower's 'claim' alert (full only).*

Old (159 billed / 159 spoken / 0 breaks / ~8 s):

> Hold everything! {claim_team} is calling bingo! The elves are checking the card right now. Keep playing, everybody. Nothing's official until North Pole review!

Full (222 billed / 200 spoken / 1 break / ~11 s):

> HOLD everything! {claim_team} is calling bingo! <break time="0.3s" /> Rudolph's nose just started blinking, so the elves are checking the card right now. Keep playing, everybody. Nothing's official until North Pole review!


#### Jump-in · 1st bingo confirmed (plays, then jump to the final segment)

*Doubles as the ramp into the final segment and as cover for the muted skip-burst (which can take up to about 30 s on the 40-press cap). Helper must un-mute at the landing song.*

Old (170 billed / 170 spoken / 0 breaks / ~11 s):

> We have a bingo! Last I checked, {first_team} grabbed first place, pending North Pole review. Crowbar just hit the door! Second and third are wide open. This is not over!

Lean (254 billed / 232 spoken / 1 break / ~15 s):

> We have a BINGO! Last I checked, {first_team} grabbed first place, pending North Pole review. <break time="0.3s" /> Crowbar just hit the door, and Blitzen lit the afterburners. Next stop: the danger zone. Second and third are wide open. This is NOT over!

Full (344 billed / 322 spoken / 1 break / ~20 s):

> We have a BINGO! Last I checked, {first_team} grabbed first place, pending North Pole review. <break time="0.4s" /> Mrs. Claus's crowbar just hit the door. Blitzen heard it and lit the afterburners, and the tower has cleared the whole workshop for the final stretch. Next stop: the danger zone. Second and third are wide open. This is NOT over!


#### Jump-in · 2nd bingo confirmed

*Standalone 'negative, the pattern is full' so it lands even if spot 12 never played.*

Old (167 billed / 167 spoken / 0 breaks / ~10 s):

> Bingo number two! Last I checked, {second_team} takes second place, pending North Pole review. Blitzen just buzzed the roof! One podium spot left, and it wants a home!

Lean (253 billed / 231 spoken / 1 break / ~15 s):

> Bingo number TWO! Last I checked, {second_team} takes second place, pending North Pole review. <break time="0.3s" /> Blitzen just buzzed the roof. The tower said negative, the pattern is full. He did it anyway! One podium spot left, and it wants a home!

Full (309 billed / 287 spoken / 1 break / ~18 s):

> Bingo number TWO! Last I checked, {second_team} takes second place, pending North Pole review. <break time="0.4s" /> Blitzen just buzzed the roof. The tower said negative. The pattern is full. He did it anyway. Dasher, sorry, TINSEL, is still looking for his helmet. One podium spot left, and it wants a home!


#### Jump-in · 3rd bingo / game over (then the jump to the awards block)

*Closes the reindeer arc and the Rudolph feud, tees up awards, photos and 'one last announcement' (your sign-off).*

Old (192 billed / 192 spoken / 0 breaks / ~11 s):

> And that's bingo number three! Last I checked, {third_team} rounds out the podium, pending North Pole review. That's the game, folks! The door's coming down. Stay tuned, one last announcement.

Lean (270 billed / 248 spoken / 1 break / ~15 s):

> And that's bingo number THREE! Last I checked, {third_team} rounds out the podium, pending North Pole review. <break time="0.4s" /> That's the game, folks! Blitzen is cleared to land, top of the class by a nose. The door's coming down. Stay tuned, one last announcement.

Full (409 billed / 365 spoken / 2 breaks / ~23 s):

> And that's bingo number THREE! Last I checked, {third_team} rounds out the podium, pending North Pole review. <break time="0.4s" /> That's the game, folks! The tower just cleared Blitzen to land. Flight School grades are in: top of the class, by a nose. Rudolph's nose. He swears it's a safety light. <break time="0.4s" /> And the door is coming down. Stay tuned for awards, photos, and one last announcement.


#### Spot 11 lead-in (live board)

Old:

> Mrs. Claus is on her way. Santa stopped knocking. That is so much worse.

Marked (Part 1):

> Mrs. Claus is on her way. Santa stopped knocking. That is SO much worse.

New (full):

> Mrs. Claus is on her way. Blitzen flew her in. Santa stopped knocking. That is SO much worse.


#### Optional new line · photo-call bumper

> Podium teams, photo time! <break time="0.3s" /> Santa Tell Me is on, the cocoa is hot, and Mrs. Claus says smile like you mean it. Last I checked, you all earned it.

165 billed / 143 spoken / 1 break / ~11 s. Not counted in any total.


### How the scenes now tie together

| Scene | Where it plays | What ties it to the rest of the night |
|---|---|---|
| Takeover | Spot 1 (Jeff's), spot 2 | Spot 2 calls back to Jeff's "reindeer" greeting, then seeds Flight School. |
| Santa locked out | Spots 2, 4, 7, 8 | Door code now fails twice (forwards, then backwards); the memo airplane is test-flown by Blitzen. |
| Elf Code | Spots 1, 2, 8, OT1, sign-off | Rule numbers unchanged; rule two ("all sleigh") remains the spine. |
| Reindeer | See the arc table | Seed (2) → tower (stinger) → day one (6) → airplane (8) → Maverick (10) → Mrs. Claus flight (11) → flyby/Tinsel (12) → bingo lines → OT. |
| Live leaderboard | Boards 3 to 14, OT2, OT4 | One break between lead-in and middle; spot 11's lead-in adds Blitzen flying Mrs. Claus in. |
| Fake Silent Night | SN-A, SN-B | Words unchanged. Cocoa and airplane callbacks are around it, not inside it. |
| First bingo jump | 1st-bingo line | Afterburners, "next stop: the danger zone", then the final segment. |
| Game over | 3rd-bingo line | Cleared to land, top of the class by a nose, door coming down, then awards and "one last announcement". |
| Awards | Santa Tell Me → Santa Baby | Silent (optional photo-call bumper). |
| Sign-off | Garrels's Silent Night | Words unchanged; "last I checked" and "legend" echo the rest. |
| Encore | After Hosanna | Cocoa machine (callbacks: spot 8's cocoa landing, Mrs. Claus's cocoa). |


---

## Part 3: credit budget

Same rule as the current plan: 1 credit per billed character, break tags included. Baselines come from `docs/run-of-show.md` v4.6 (6,193 subtotal, 6,503 with a 5% re-roll buffer). Options:

- **A · Markup only (Part 1).** Same words everywhere, new punctuation and breaks. Spot 6 is re-recorded (it was a reused clip).
- **B · Lean.** A plus the reindeer seed, tower, day-one, Maverick, flyby, game-over and OT3 additions at modest length.
- **C · Full.** B plus the longer versions, the airplane/keypad beats, spot 11's lead-in, the claim line, and OT1.

### Per clip (billed characters)

| Clip | Current | A · Markup | B · Lean | C · Full |
|---|---|---|---|---|
| Spot 1 (Jeff) | 677 | 723 | 723 | 723 |
| Spot 2 | 181 | 203 | 344 | 476 |
| Spot 4 | 152 | 202 | 202 | 274 |
| Spot 6 (reused clip, 0 now) | 0 | 222 | 282 | 405 |
| Spot 8 | 183 | 227 | 227 | 301 |
| Spot 10 | 205 | 252 | 330 | 372 |
| Spot 12 | 177 | 245 | 282 | 350 |
| SN-A | 71 | 96 | 96 | 96 |
| SN-B | 152 | 176 | 176 | 176 |
| OT1 | 184 | 207 | 207 | 275 |
| OT3 | 198 | 245 | 294 | 345 |
| Sign-off (locked) | 647 | 628 | 628 | 628 |
| Encore (locked) | 238 | 263 | 263 | 263 |
| Stinger · Jingle Bell Rock | 104 | 126 | 126 | 126 |
| Stinger · Grinch | 106 | 108 | 108 | 108 |
| Stinger · Run Run Rudolph | 100 | 100 | 118 | 141 |
| Stinger · Bieber | 118 | 142 | 142 | 142 |
| Stinger · Mariah duet | 125 | 125 | 125 | 125 |
| Claim line | 159 | 181 | 181 | 222 |
| 1st bingo | 170 | 192 | 254 | 344 |
| 2nd bingo | 167 | 189 | 253 | 309 |
| 3rd bingo / game over | 192 | 214 | 270 | 409 |

The stinger rows show the v4.5 rewording (Kelly, Bieber, Mariah duet; 553 together). The old total uses the doc's 535 (pre-reword wording), so part of the stinger increase is the reword itself. Run Run Rudolph full (141) and the Mariah line (125) are over the 80 to 120 stinger cap; the hybrid recommendation uses the 118-character lean Rudolph. The spoken-character figure for every clip is in Part 1 and Part 2.

### Live boards (typed at night, so estimated)

Boards are assembled at runtime from a lead-in, one middle and an outro with team names inserted, so the cost depends on the names. The current plan budgets about **1,467 for the 7 timeline boards and 438 for the 2 overtime boards**. Using the same sample names for old and new text (sample line ≈ 250 to 270 characters), the change is:

| | Current plan | A and B | C |
|---|---|---|---|
| 7 timeline boards | 1,467 | 1,635 | 1,656 |
| 2 overtime boards | 438 | 484 | 484 |

(Mostly the one 0.4 s break per board, about +22 each, plus a few caps/ellipses; C adds spot 11's longer lead-in.)

### Totals

| | Current plan | A · Markup | B · Lean | C · Full |
|---|---|---|---|---|
| Timeline spots (1, 2, 4, 6, 8, 10, 12) | 1,575 | 2,074 | 2,390 | 2,901 |
| SN-A + SN-B | 223 | 272 | 272 | 272 |
| OT1 + OT3 | 382 | 452 | 501 | 620 |
| Sign-off | 647 | 628 | 628 | 628 |
| Encore | 238 | 263 | 263 | 263 |
| Stingers (5) | 535 | 601 | 619 | 642 |
| Podium jump-ins (4) | 688 | 776 | 958 | 1,284 |
| Timeline boards (7) | 1,467 | 1,635 | 1,635 | 1,656 |
| Overtime boards (2) | 438 | 484 | 484 | 484 |
| **Subtotal (picked takes)** | 6,193 | 7,185 | 7,750 | 8,750 |
| + 5% re-roll buffer | 310 | 359 | 388 | 438 |
| **Night-of preferred total** | 6,503 | 7,544 | 8,138 | 9,188 |
| Change vs the 6,503 plan | n/a | +1,041 | +1,635 | +2,685 |
| Balance left of 37,661 after that total | 31,158 | 30,117 | 29,523 | 28,473 |

### What recording really costs (auditions)

The guide's method for expressive reads is **several takes**, and every rejected take is billed in full. The plan above assumes one picked take per clip, same as the 6,503 plan. If you want to audition the pre-recorded clips (live clips are generated once at night; add about 10% for re-rolls):

| | A · Markup | B · Lean | C · Full |
|---|---|---|---|
| Pre-recorded clips, one take | 4,290 | 4,673 | 5,326 |
| Whole plan at **2 takes** per pre-recorded clip | 11,765 | 12,731 | 14,418 |
| Whole plan at **3 takes** per pre-recorded clip | 16,055 | 17,404 | 19,744 |

All of these fit inside the 37,661 balance. These are planning figures, not a request: **no credits are spent until you OK a number.** The voice A/B (full, mini, or skip) is still unanswered and is not included.

Dress-rehearsal live clips (a fake first-bingo, game-over and one board) would add about 1,500 to 2,000 on top, only if you want a rehearsal with real audio.


### Recommendation

Pick **B · Lean for everything, with the reindeer spots at full length (C versions of spots 2, 6, 10, 12, the 1st/2nd/3rd bingo lines, OT3)**. Priced: subtotal **8,451**, with the 5% buffer **8,874** (+2,371 vs the 6,503 plan; 28,787 left of 37,661). Choose clip by clip if you prefer.


---

## Open items (nothing built)

- Helper: the 1st-bingo clip should cover the muted skip-burst, then un-mute at the landing song. Needs a desk test.
- Helper/live generator: new board assembly string (one 0.4 s break), per-clip voice settings (stability, style 0), and the final wording in `helper/run-of-show.json` and `manifest.json` once approved. Not touched.
- `tools/generate_clip.py` settings (style 0.45, similarity 0.8) should be corrected per the guide before recording.
- Run-of-show doc and Page: v4.6 text is still the source until you approve v5.

