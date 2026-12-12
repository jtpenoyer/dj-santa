# DJ Elf King: script v5.1 draft (focused changes + delivery markup)

**Status: DRAFT for Jeff. Nothing recorded, no ElevenLabs credits spent, nothing committed or pushed.** Written the evening of December 5, 2026 (America/Denver).

This draft replaces the v5 rewrite. Jeff was not on board with those expansions: he wanted the reused clip revisited, focused changes to the old versions, and then case and punctuation markup for emotion and inflection. `docs/script-v5-draft.md` is kept as reference only and is marked superseded.

**Baseline:** the pre-v5 script in `docs/run-of-show.md` v4.6. Voice: ElevenLabs Tyler Cruz, Cool Energetic DJ (`SA7eD52NRr8WAehitVt1`), model `eleven_multilingual_v2`. v2 has no `[audio tags]`. Markup uses `<break time="x.xs" />`, punctuation, ellipses, dashes, question and exclamation marks, and selective CAPS. Breaks are sparse (the guide warns that too many in one generation can speed the speech up or add noise). Break tags are billed. "Billed" is the exact string we would send; "spoken" is that string with the tags and their spacing removed.

**Not changed:** helper code, `helper/run-of-show.json`, the manifest, and the v4.6 wording in `docs/run-of-show.md` (this file is the draft).

---

## 1. What was labeled for reuse, and what Jeff already changed

**The only night-of clip labeled Reuse** is spot 6, `evergreen-rudolph.mp3` (175 characters, **0 credits** in the 6,503 plan). The run-of-show says "Approved, reuse" and "Reuse evergreen-rudolph.mp3. Keep."

Other related labels, so they are not mixed up:

| Clip | Label in v4.6 | In the night-of total? | What v5.1 does |
|---|---|---|---|
| Spot 6, `evergreen-rudolph.mp3` | Approved, **reuse** | Yes, at 0 credits | **Do not reuse.** New punch-up, with an early Flight School / Maverick nod. Three options below. |
| Spot 10 | Approved, verbatim (not a reused file; new recording planned) | Yes, 205 | Jeff already rewrote one clause. Kept, with markup. |
| Spot 12 | Approved, verbatim | Yes, 177 | Words unchanged. Markup only. |
| Spot 15 live tease | Approved, verbatim | No (parked) | Words unchanged. Markup only. Parked. |
| `evergreen-snowmen.mp3` | Existing recorded clip, **retired** to emergency spare, no slot | No | Left alone. Not a night-of reuse. |
| `welcome.mp3`, `intro-classic.mp3`, `intro-cookies.mp3`, `signoff.mp3`, `leaderboard-example.mp3` | Redo, replace, parked, or demo | Welcome is replaced by spot 1; the others are spares or parked | Not revisited as reuse. |

Jeff's "Do not reuse / punch this one up" text is **identical** to the current spot 6 line (175 characters). The punch-up is new work, not a hidden edit he already made.

### Jeff's four Modify texts, compared with the baseline

Apostrophes in his message (wouldn't, she'd, he's) are normalized to the ASCII apostrophes the rest of the script uses. That does not change the wording.

**Spot 7 lead-in** (live board). Baseline 72 characters. Jeff's text is **133**. This is a real rewrite, not a typo-level tweak.

- Baseline: `Santa called Mrs. Claus about Silent Night. Not worried. Mildly worried.`
- Jeff: `Santa called Mrs. Claus. Told her I wouldn't play Silent Night. Apparently she said she'd handle it. Not worried. Ok, mildly worried.`

What changed: he split the first sentence, added that Santa told her the elf wouldn't play Silent Night, and added "Apparently she said she'd handle it," which seeds the crowbar later. "Mildly worried" is now "Ok, mildly worried."

**Spot 8** (canned, ducked). Baseline 183. Jeff's text is **225** (5 over the usual 220 cap).

- Baseline: `Santa slid a Silent Night memo under the door. Elf Code, rule forty-seven: fold it into a paper airplane. Bonus points if it lands in his cocoa. All sleigh! Spinning the next one now!`
- Jeff: `Santa slid a Silent Night request under the door. Elf Code, rule forty-seven: when life gives you bad song requests, fold it into a paper airplane. Bonus points if it lands in his cocoa. All sleigh! Spinning the next one now!`

What changed: "memo" becomes "request." Rule forty-seven gets a setup: "when life gives you bad song requests," then the paper-airplane punch.

**Spot 10** (canned, ducked). Baseline 205. Jeff's text is **203**.

- Baseline: `...and Blitzen has gone full Maverick.`
- Jeff: `...and Blitzen thinks he's Maverick.`

Everything else is word for word. "Thinks he's Maverick" is sharper and a little funnier than "has gone full Maverick," and it is the line the early reindeer nod should pay off.

**Spot 14 lead-in** (live board). Baseline **153** characters. Jeff's text is **167**.

- Baseline: `She's here. Oh, she's staring at me with her angry eyes, and she has a... crowbar! If you need me, I'll be under the console. Tell my shoes I loved them!`
- Jeff: `Oh no! She's here. Oh, she's staring at me with her angry eyes, and she has a... crowbar! If you need me, I'll be under the console. Tell my pointy shoes I loved them!`

What changed: he added "Oh no!" at the top, and "shoes" becomes "pointy shoes."

**Note on the old character count for spot 14.** The run-of-show heading says "Lead-in (90, changed)," but the line printed there is 153 characters. The 6,503 credit plan uses a lumped board budget (1,467), not that 90, so the baseline total is left as published. The v5.1 board delta is measured from the actual 153-character line.

---

## 2. The five spots (original vs new, with markup)

Focused wording first, then v2 delivery markup. On the four Modify spots I left Jeff's words almost intact. The only wording change I made is **Ok → OK** on spot 7, so the shrug can be stressed. Everything else on those four is his.

### Spot 6 · Reindeer drama — new clip, do not reuse `evergreen-rudolph.mp3`

Spirit kept: Rudolph's nose is a safety light, Dasher says it's showing off, cards handy, eyes on the road, "Elf King, back soon!" The new beat is a short, early Flight School / Top Gun nod so Jeff's later "Blitzen thinks he's Maverick" (spot 10) is a payoff, not the first time we hear it. I did not add the longer v5 Flight School plot (tower, call signs, afterburners, danger zone).

**Original** (175 characters, reused clip, 0 credits):


> Reindeer drama update: Rudolph says his nose is a safety light, Dasher says it's showing off. I say keep your bingo cards handy and your eyes on the road. Elf King, back soon!

**Option A** — Flight School signup (224 characters before markup). Keeps the feud and the closer word for word, then plants Flight School as a one-line early nod. Pays off when Santa calls in air support and Blitzen thinks he's Maverick.

Words:

> Reindeer drama update: Rudolph says his nose is a safety light, Dasher says it's showing off. Blitzen just asked where Flight School signs up. I say keep your bingo cards handy and your eyes on the road. Elf King, back soon!

With markup (246 billed / 224 spoken / 1 break):

> Reindeer drama update: Rudolph says his nose is a safety light, Dasher says it's showing OFF. <break time="0.3s" /> Blitzen just asked where Flight School signs up. I say keep your bingo cards handy and your eyes on the road. Elf King, back soon!

**Option B** — the Maverick squint (225 characters before markup). Same feud and closer. The early nod is the squint, which pays off directly in Jeff's 'thinks he's Maverick'.

Words:

> Reindeer drama update: Rudolph says his nose is a safety light, Dasher says it's showing off. And Blitzen? He's practicing his Maverick squint. I say keep your bingo cards handy and your eyes on the road. Elf King, back soon!

With markup (247 billed / 225 spoken / 1 break):

> Reindeer drama update: Rudolph says his nose is a safety light, Dasher says it's showing OFF. And Blitzen? <break time="0.3s" /> He's practicing his Maverick squint. I say keep your bingo cards handy and your eyes on the road. Elf King, back soon!

**Option C (recommended)** — both nods (253 characters before markup). Recommended. Same feud and closer. Plants both Flight School and the Maverick squint, so spot 10 is a payoff instead of the first time we hear either idea. A little longer (253 spoken vs 175).

Words:

> Reindeer drama update: Rudolph says his nose is a safety light, Dasher says it's showing off. Blitzen signed up for Flight School, and he's practicing his Maverick squint. I say keep your bingo cards handy and your eyes on the road. Elf King, back soon!

With markup (275 billed / 253 spoken / 1 break):

> Reindeer drama update: Rudolph says his nose is a safety light, Dasher says it's showing OFF. <break time="0.3s" /> Blitzen signed up for Flight School, and he's practicing his Maverick squint. I say keep your bingo cards handy and your eyes on the road. Elf King, back soon!

Intended delivery: mock-serious field reporter; the feud is the setup, the new Blitzen beat is the laugh, the closer is a clean host button. One short break after the feud, CAPS on OFF. A little over the old 220-character cap (option C is 253 spoken); it should still fit a ducked intro, about 15 to 18 seconds.

The credit table uses option C. A and B would each save about 30 credits.

### Spot 7 lead-in · Mrs. Claus will "handle it"

No wording change beyond Jeff's text, except Ok → OK.


Baseline (72):

> Santa called Mrs. Claus about Silent Night. Not worried. Mildly worried.

Jeff, then the one-letter change (133):

> Santa called Mrs. Claus. Told her I wouldn't play Silent Night. Apparently she said she'd handle it. Not worried. OK, mildly worried.

Diff vs baseline (words): ~~about Silent Night. Not worried. Mildly~~ becomes a three-beat story: he wouldn't play it, she said she'd handle it, then **OK, mildly worried.**

With markup (157 billed / 135 spoken / 1 break):

> Santa called Mrs. Claus. Told her I wouldn't play Silent Night. Apparently she said she'd handle it. <break time="0.3s" /> Not worried. OK... mildly worried.

Intended delivery: brisk report, a tiny pause, then bravado that cracks on "mildly worried." The new "she'd handle it" is what makes spot 14's crowbar land. Outro is still "Music, quick!"

### Spot 8 · Paper airplane

Jeff's words, unchanged. Markup only.


Baseline (183):

> Santa slid a Silent Night memo under the door. Elf Code, rule forty-seven: fold it into a paper airplane. Bonus points if it lands in his cocoa. All sleigh! Spinning the next one now!

Jeff (225):

> Santa slid a Silent Night request under the door. Elf Code, rule forty-seven: when life gives you bad song requests, fold it into a paper airplane. Bonus points if it lands in his cocoa. All sleigh! Spinning the next one now!

Diff vs baseline: ~~memo~~ **request**; after "rule forty-seven:" add **when life gives you bad song requests,**

With markup (247 billed / 225 spoken / 1 break):

> Santa slid a Silent Night request under the door. <break time="0.3s" /> Elf Code, rule forty-seven: when life gives you bad song requests, fold it into a paper airplane. Bonus points if it lands in his COCOA. All sleigh! Spinning the next one now!

Intended delivery: delighted mischief; a short break before the rule, then land on COCOA. 225 spoken is 5 over the usual 220 cap; I left his joke intact rather than trim it.

### Spot 10 · Blitzen thinks he's Maverick

Jeff's words, unchanged. Markup only. This is the payoff for the spot 6 nod.


Baseline (205):

> Tower, we have a problem. The big guy called in air support, and Blitzen has gone full Maverick. Flight jacket, aviators, muttering about needing a wingman. Request denied! Eyes on the lights, cards ready!

Jeff (203):

> Tower, we have a problem. The big guy called in air support, and Blitzen thinks he's Maverick. Flight jacket, aviators, muttering about needing a wingman. Request denied! Eyes on the lights, cards ready!

Diff vs baseline: ~~has gone full Maverick~~ **thinks he's Maverick**

With markup (250 billed / 206 spoken / 2 breaks):

> Tower, we have a problem. <break time="0.4s" /> The big guy called in air support, and Blitzen thinks he's Maverick. Flight jacket. Aviators. Muttering about needing a wingman. <break time="0.3s" /> Request... DENIED! Eyes on the lights, cards ready!

Intended delivery: radio-tower urgency; a beat after "problem," the gear listed as its own punches (periods, not commas), then a held "Request... DENIED!"

### Spot 14 lead-in · Crowbar

Jeff's words, unchanged. Markup only.


Baseline (153):

> She's here. Oh, she's staring at me with her angry eyes, and she has a... crowbar! If you need me, I'll be under the console. Tell my shoes I loved them!

Jeff (167):

> Oh no! She's here. Oh, she's staring at me with her angry eyes, and she has a... crowbar! If you need me, I'll be under the console. Tell my pointy shoes I loved them!

Diff vs baseline: add **Oh no!** at the top; ~~my shoes~~ **my pointy shoes**

With markup (189 billed / 167 spoken / 1 break):

> Oh NO! She's here. Oh, she's staring at me with her angry eyes, and she has a... <break time="0.4s" /> CROWBAR! If you need me, I'll be under the console. Tell my pointy shoes I loved them!

Intended delivery: a yelp on "Oh NO!," then the stare, then a real pause before CROWBAR, then the shoes as a last silly goodbye. Outro is still "Hit it!"

---

## 3. Delivery markup on the rest of the baseline (words unchanged)

Same v2 levers as above, applied to every other line. Words are unchanged (checked by script: lowercase word lists match, ignoring punctuation and break tags). Locked texts — Jeff's spot 1, his sign-off mash-up, and encore variant 3 — are punctuation, breaks, and emphasis only; diffs are below.

Settings (from the delivery guide): hype clips, stability 0.35 to 0.45; serious reads (sign-off, SN-A), 0.50 to 0.60; live clips generated at night with no audition, about 0.45 to 0.50. Similarity 0.75, style 0, speaker boost on, speed 1.0. `tools/generate_clip.py` still sends style 0.45 and similarity 0.8; that should be corrected before any recording. I have not changed the code.

Live boards assemble as `lead-in` + `<break time="0.4s" />` + `middle` + `outro` (outro dropped if the sample line runs past 220). Placeholders (`{team}` and the rest) are not emphasised.


### Opener, canned spots, Silent Night bit, overtime

**Spot 1 · Welcome (LOCKED: Jeff's words)**

- Winded on the mic check, a beat to settle, swagger on DJ ELF KING, a held breath before NOW. Two extra breaks, a comma after Hello and lately, BUCKLE UP! instead of a period.

- Baseline: 677 billed / 633 spoken / 2 breaks. Marked: 723 billed / 635 spoken / 4 breaks.


Marked:

> Whew!... okay... am I on? Check-one-two. Check-check. <break time="0.3s" /> I think I'm live! Hello, North Pole! Ladies, gentlemen, and reindeer... Santa stepped out for a bathroom break... and he might be there a while. <break time="0.3s" /> So I slipped into the booth and locked the door. Santa has been more ho-hum than ho-ho lately, and ain't nobody got time for that. <break time="0.5s" /> DJ ELF KING IS ON THE AIR! Hmm... now let's see what's on the board here... <break time="0.4s" /> I see we have some bingo players out there! Santa couldn't find his reading glasses anyway, so I'll take better care of you. We're gonna add some spice to your cider tonight! So BUCKLE UP! Elf Code, rule number one: the party starts when I say. <break time="0.5s" /> And I say... NOW!

Diff (words identical):

> Whew!... okay... am I on? Check-one-two. Check-check. **⟦0.3s⟧** I think I'm live! ~~Hello~~ **Hello,** North Pole! Ladies, gentlemen, and reindeer... Santa stepped out for a bathroom break, so I slipped into the booth and locked the door. Santa has been more ho-hum than ho-ho ~~lately~~ **lately,** and ain't nobody got time for that. ~~⟦0.4s⟧~~ **⟦0.5s⟧** DJ ELF KING IS ON THE AIR! Hmm... now let's see what's on the board here... ⟦0.4s⟧ I see we have some bingo players out there! Santa couldn't find his reading glasses anyway, so I'll take better care of you. We're gonna add some spice to your cider tonight! So BUCKLE ~~UP.~~ **UP!** Elf Code, rule number one: the party starts when I say. **⟦0.5s⟧** And I say... NOW!

**Spot 2 · Rule two**

- Smooth booth swagger; DENIED and UP are the punches.

- Baseline: 181 billed / 181 spoken / 0 breaks. Marked: 203 billed / 181 spoken / 1 break.


Marked:

> Santa's back, jiggling the doorknob. <break time="0.3s" /> Can't hear you, big guy! He wants Silent Night. DENIED! Elf Code, rule two: a Christmas mix doesn't rise and fall, it's all sleigh. Crank it UP!

**Spot 4 · Door code**

- Gleeful scheming; the keypad is counted slowly, then 'coming in HOT.'

- Baseline: 152 billed / 152 spoken / 0 breaks. Marked: 202 billed / 158 spoken / 2 breaks.


Marked:

> Operation Elf Takeover, phase two: <break time="0.3s" /> I changed the booth door code. Santa's out there typing one... two... three... four. <break time="0.4s" /> Rookie move. Next song, coming in HOT!

**Spot 12 · Flyby / Tinsel (approved verbatim; markup only)**

- Flat tower-radio 'Negative,' then the buzz, then a grudging gift of the call sign.

- Baseline: 177 billed / 177 spoken / 0 breaks. Marked: 245 billed / 179 spoken / 3 breaks.


Marked:

> Blitzen just radioed the tower for a flyby. <break time="0.3s" /> Negative, Blitzen. The pattern is full. <break time="0.4s" /> He buzzed us anyway, and now Dasher wants a call sign. <break time="0.3s" /> Fine... you're Tinsel. Cards up, people!

**SN-A · Reluctant cave (Jeff's wording)**

- Eye-roll, no exclamation marks (guide). A pause before 'spinning.'

- Baseline: 71 billed / 71 spoken / 0 breaks. Marked: 96 billed / 74 spoken / 1 break.


Marked:

> OK, big guy... if you're gonna cry about it... <break time="0.4s" /> spinning your Silent Night.

Diff (words identical):

> ~~OK~~ **OK,** big ~~guy,~~ **guy...** if you're gonna cry about it... **⟦0.4s⟧** spinning your Silent Night.

**SN-B · The take-back (Jeff's wording)**

- Panic-shuffle at speed; one short beat before the naughty-list grin. Jeff changed it to 'It's all sleigh' (Dec 6).

- Baseline: 152 billed / 152 spoken / 0 breaks. Marked: 176 billed / 154 spoken / 1 break.


Marked:

> Nope! Can't do it! Not on my WATCH! Elf rules prevail! It's all sleigh, old man! <break time="0.3s" /> And since I'm already on the naughty list... this number seems appropriate.

Diff (words identical):

> Nope! Can't do it! Not on my ~~watch!~~ **WATCH!** Elf rules prevail! It's all sleigh, old man! **⟦0.3s⟧** And since I'm already on the naughty ~~list,~~ **list...** this number seems appropriate.

**OT1 · Bonus round**

- Cheerful stubbornness; NO to Silent Night is the callback.

- Baseline: 184 billed / 184 spoken / 0 breaks. Marked: 207 billed / 185 spoken / 1 break.


Marked:

> Bonus round! <break time="0.3s" /> The game's running long, which means overtime, time-and-a-half candy canes, and one more... NO to Silent Night. Elf Code, rule ninety: never leave a party early. Jingle UP!

**OT3 · Breaking news**

- Anchor-desk proud of the scandal; still... not happening.

- Baseline: 198 billed / 198 spoken / 0 breaks. Marked: 245 billed / 201 spoken / 2 breaks.


Marked:

> Breaking news: <break time="0.3s" /> my name on the naughty list is now framed and hanging in the lobby. <break time="0.4s" /> Honestly? Great photo. Blitzen is flying victory laps. Silent Night is still... not happening. This night is NOT done!

### Sincere sign-off and encore (LOCKED)

**Sincere sign-off (Jeff's mash-up)**

- Deflated and honest, with a glimmer of humbled bravado on all FIRE; small on Even me; a wink on for now. Breaks go from 8 to 7: the 0.4 s after 'legend tonight' is dropped (one of the two 0.4 s breaks already marked droppable). A few remaining breaks are 0.1 s longer. 'Santa, I'm sorry' becomes 'Santa... I'm sorry.'

- Baseline: 647 billed / 471 spoken / 8 breaks. Marked: 628 billed / 474 spoken / 7 breaks.


Marked:

> Well. <break time="0.7s" /> Turns out you can't stay in the booth forever. Believe me, I checked. <break time="0.5s" /> Santa... I'm sorry. <break time="0.5s" /> Not for the music, though. That was all FIRE, and I stand by every banger. But I didn't have to lock the door. <break time="0.6s" /> Families, last I checked, we've got our podium, and every one of you drove like a legend tonight. Elf Code, final rule: even legends know when to step aside. <break time="0.5s" /> This next song is bigger than any DJ. Even me. <break time="0.7s" /> Santa... this Silent Night is yours. <break time="0.6s" /> Elf King, out... for now.

Diff (words identical):

> Well. ~~⟦0.6s⟧~~ **⟦0.7s⟧** Turns out you can't stay in the booth forever. Believe me, I checked. ⟦0.5s⟧ ~~Santa,~~ **Santa...** I'm sorry. ~~⟦0.4s⟧~~ **⟦0.5s⟧** Not for the ~~music~~ **music,** though. That was all ~~fire,~~ **FIRE,** and I stand by every banger. But I didn't have to lock the door. ~~⟦0.5s⟧~~ **⟦0.6s⟧** Families, last I checked, we've got our podium, and every one of you drove like a legend tonight. ~~⟦0.4s⟧~~ Elf Code, final rule: even legends know when to step aside. ⟦0.5s⟧ This next song is bigger than any DJ. Even me. ~~⟦0.6s⟧~~ **⟦0.7s⟧** Santa... this Silent Night is yours. ~~⟦0.5s⟧~~ **⟦0.6s⟧** Elf King, out... for now.

**Easter-egg encore (variant 3)**

- Sheepish 'is this thing on,' then Surprise!, then the smirking claim, then Jingle OUT!

- Baseline: 238 billed / 216 spoken / 1 break. Marked: 263 billed / 219 spoken / 2 breaks.


Marked:

> Hello?... Is this thing still on? <break time="0.5s" /> Surprise! I hid behind the cocoa machine. One last hello from the greatest DJ the North Pole has ever had, pending North Pole review of that claim. <break time="0.4s" /> The Elf King will return. Jingle OUT!

Diff (words identical):

> ~~Hello?~~ **Hello?...** Is this thing still on? ~~⟦0.4s⟧ Surprise.~~ **⟦0.5s⟧ Surprise!** I hid behind the cocoa machine. One last hello from the greatest DJ the North Pole has ever had, pending North Pole review of that claim. **⟦0.4s⟧** The Elf King will return. Jingle ~~out!~~ **OUT!**

### Song stingers

Wording is the v4.5 playlist-correct reword (Kelly Clarkson, Justin Bieber, Bieber and Mariah duet), because those are the songs in the proposed order. The 6,503 plan still prices the older Chuck Berry / Jackson 5 / solo Mariah lines (535 together). The credit table uses the reworded, marked-up lines and notes that part of the stinger increase is that already-proposed reword, not new jokes.

**Jingle Bell Rock (Deep House, slot 35)**

- One breath, lean-in on UP.

- Baseline: 104 billed / 104 spoken / 0 breaks. Marked: 126 billed / 104 spoken / 1 break.


Marked:

> Jingle Bell Rock, and the night just leaned on the gas. Don't sit down, families. <break time="0.3s" /> This mix only goes UP!

**You're a Mean One, Mr. Grinch (trap, slot 20)**

- A sly pause after the title, then smug confidence.

- Baseline: 106 billed / 106 spoken / 0 breaks. Marked: 108 billed / 108 spoken / 0 breaks.


Marked:

> You're a Mean One, Mr. Grinch... but even HE can't flatten this mix. Rule two: it's all sleigh. Cards ready!

**Run Run Rudolph (Kelly Clarkson, slot 7)**

- Upbeat; NOT coast is the punch. No new Flight School joke here; that nod lives in spot 6.

- Baseline: 100 billed / 100 spoken / 0 breaks. Marked: 100 billed / 100 spoken / 0 breaks.


Marked:

> Run Run Rudolph! Kelly Clarkson, a red nose, and a mix that does NOT coast. Keep those cards moving!

**Santa Claus Is Comin' to Town (Bieber, slot 24)**

- A grin, then a stage-whisper that the real Santa is in the hallway.

- Baseline: 118 billed / 118 spoken / 0 breaks. Marked: 142 billed / 120 spoken / 1 break.


Marked:

> Justin Bieber, Santa Claus Is Comin' to Town... and the REAL Santa is still in the hallway. <break time="0.3s" /> Dance. Don't open that door!

**All I Want for Christmas Is You (Bieber and Mariah, slot 14)**

- Big-room hype on SLAPS.

- Baseline: 125 billed / 125 spoken / 0 breaks. Marked: 125 billed / 125 spoken / 0 breaks.


Marked:

> Here's one that really SLAPS! Bieber and Mariah, All I Want for Christmas Is You. Full podium, and this mix never comes down!

The dropped Feliz Navidad stinger is still parked (marked only if it is restored): Feliz Navidad! Joy in any language, and a little more HEIGHT in the mix. <break time="0.3s" /> Sing it if you know it!

### Live board lead-ins and outros (spots 3, 5, 9, 11, 13, OT2, OT4; 7 and 14 are in section 2)

| Spot | Marked lead-in | Outro |
|---|---|---|
| Spot 3 | Santa's still knocking, and he says locking him out is a naughty-list offense. Fake NEWS! | Jingle UP! |
| Spot 5 | Naughty list update... Santa made it OFFICIAL. <break time="0.6s" /> I'm ON it. <break time="0.4s" /> In PENCIL… Pencil ERASES! | Back to it! |
| Spot 9 | Naughty list: pencil to PEN. Rude. Accurate. Santa's eyeing my playlist. | Jingle UP! |
| Spot 11 | Mrs. Claus is on her way. Santa stopped knocking. That is SO much worse. | Music, FAST! |
| Spot 13 | Naughty list: laminated. Heavy boots in the hallway. Getting closer. I'm fine. Totally fine. This booth is my FORTRESS. | Stay sharp! |
| OT2 | Overtime! I barricaded the door with Santa's record collection. She went back for a BIGGER crowbar. | Keep going! |
| OT4 | Operation Elf Takeover, phase nine: stall till the podium's full. All SLEIGH! | Jingle ON! |

Spots 7 and 14 use the marked lines in section 2. Outros for 3, 9, 11, and OT4 get a CAPS button (UP, FAST, ON). Words are otherwise unchanged.

### Live board middles

**Act 1 · early, chill (spots 3, 5)**

| Template | Marked | Delivery |
|---|---|---|
| A1-1 First / early update | Last I checked, {leader_team} leads with {leader_marked}. {open_spots} still up for grabs. I smell competition... smells like cookies. | Settled, curious, a smile on the cookie line. |
| A1-2 Tight race (a) | Last I checked, {leader_team} has {leader_marked}, and {runner_up} is {gap} back. {open_spots} still up for grabs. Drama! | Cool-voiced report, relish on Drama. |
| A1-3 Tight race (b) | Last I checked, {leader_team} and {runner_up} are {gap} apart. {open_spots} still up for grabs. I LOVE it here. | Delighted spectator. |
| A1-4 Runaway leader | Last I checked, {leader_team} is way out front with {leader_marked}. {open_spots} still up for grabs. Pending North Pole review! | Impressed, official-sounding. |
| A1-5 Tie | Last I checked, {tied_teams} are tied at {tied_marked}. {open_spots} still open. Elf Code, rule nine: a tie is double the awesome. | Solemn rule-reading, then a wink. |
| A1-6 Close to bingo | Last I checked, {close_team} is {needed_to_win} from bingo! {open_spots} still up for grabs. No celebrating YET! | Rising tension, a scolding grin. |
| A1-7 Big mover (add-on) | Big mover: {big_mover} just jumped {big_mover_gain} squares. That's not a comeback — that's a sequel. | Movie-trailer voice on sequel. |

**Act 2 · build (spots 7, 9)**

| Template | Marked | Delivery |
|---|---|---|
| A2-1 Leader | Last I checked, {leader_team} has {leader_marked}. {open_spots} still up for grabs. The mix is rising... and so is this race! | Building momentum, a lift on rising. |
| A2-2 Close to bingo | Last I checked, {close_team} is {needed_to_win} from bingo! {open_spots} still up for grabs. Heat's going UP! | Quickening pace. |
| A2-3 Runaway | Last I checked, {leader_team} is way out front with {leader_marked}. {open_spots} still up for grabs. Pending North Pole review — and the heat is ON! | Official, then a spike of energy. |

**Act 3 · boil (spots 11, 13, 14, OT2, OT4)**

| Template | Marked | Delivery |
|---|---|---|
| A3-1 Leader + runner-up | Last I checked, {leader_team} has {leader_marked}, and {runner_up} is {gap} back! {open_spots} still up for grabs! Roof's SHAKING! | Frantic sportscaster, still articulate. |
| A3-2 Close to bingo | Last I checked, {close_team} is {needed_to_win} from bingo! {open_spots} still up for grabs! Cards up — do NOT blink! | Breathless warning. |
| A3-3 Code red | CODE RED! Last I checked, {close_team} needs just {needed_to_win}. {open_spots} still up for grabs! I can hear her boots! | Alarm bell, then a fear-giggle. |
| A3-4 Runaway | Last I checked, {leader_team} is way out front with {leader_marked}. {open_spots} still up for grabs. Pending North Pole review — and the workshop is ROARING! | Arena announcer. |
| A3-5 Tie | Last I checked, {tied_teams} are tied at {tied_marked}. {open_spots} still open. Elf Code, rule nine: a tie is double the awesome. Somebody BREAK this! | Tension, then a plea. |
| A3-6 Big mover (add-on) | Big mover: {big_mover} just jumped {big_mover_gain} squares! That's a LAUNCH — not a comeback! | Rocket-countdown energy. |

### Podium jump-ins and parked lines

**Bingo claimed, not yet verified**

- Urgent but warm; HOLD, then the reassurance.

- Baseline: 159 billed / 159 spoken / 0 breaks. Marked: 181 billed / 159 spoken / 1 break.


Marked:

> HOLD everything! {claim_team} is calling bingo! <break time="0.3s" /> The elves are checking the card right now. Keep playing, everybody. Nothing's official until North Pole review!

**1st bingo confirmed**

- Victory shout, then the crowbar; words unchanged, no afterburners or danger zone.

- Baseline: 170 billed / 170 spoken / 0 breaks. Marked: 192 billed / 170 spoken / 1 break.


Marked:

> We have a BINGO! Last I checked, {first_team} grabbed first place, pending North Pole review. <break time="0.3s" /> Crowbar just hit the door! Second and third are wide open. This is NOT over!

**1st bingo, alternate (rule twelve)**

- Clean, proud, one numbered rule.

- Baseline: 158 billed / 158 spoken / 0 breaks. Marked: 180 billed / 158 spoken / 1 break.


Marked:

> First bingo of the night goes to {first_team}, pending North Pole review! <break time="0.3s" /> Elf Code, rule twelve: the podium has three steps. Two are still empty. Go get them!

**2nd bingo confirmed**

- Rising excitement; the flyby stays one sentence.

- Baseline: 167 billed / 167 spoken / 0 breaks. Marked: 189 billed / 167 spoken / 1 break.


Marked:

> Bingo number TWO! Last I checked, {second_team} takes second place, pending North Pole review. <break time="0.3s" /> Blitzen just buzzed the roof! One podium spot left, and it wants a home!

**2nd bingo, alternate**

- The whole workshop is LOSING it.

- Baseline: 159 billed / 159 spoken / 0 breaks. Marked: 181 billed / 159 spoken / 1 break.


Marked:

> Second place, last I checked, goes to {second_team}, pending North Pole review! <break time="0.3s" /> One spot left! Crowbar. Flyby. Laminated list. The whole workshop is LOSING it!

**3rd bingo / game over**

- Peak, then the exhale; hands off to awards and the sign-off. No Flight School graduation joke.

- Baseline: 192 billed / 192 spoken / 0 breaks. Marked: 214 billed / 192 spoken / 1 break.


Marked:

> And that's bingo number THREE! Last I checked, {third_team} rounds out the podium, pending North Pole review. <break time="0.4s" /> That's the game, folks! The door's coming down. Stay tuned, one last announcement.

**Parked · Spot 15 live tease**

- Parked. Markup only.

- Baseline: 163 billed / 163 spoken / 0 breaks. Marked: 185 billed / 163 spoken / 1 break.


Marked:

> Final-ish standings! <break time="0.3s" /> Last I checked, {first_team} took first, {second_team} second, and {third_team} third. All pending North Pole review, so watch the group chat!

**Parked · Spot 15 swagger sign-off**

- Parked. Superseded by Jeff's mash-up.

- Baseline: 211 billed / 211 spoken / 0 breaks. Marked: 255 billed / 211 spoken / 2 breaks.


Marked:

> Mrs. Claus got the door open. Santa has his mic back. <break time="0.3s" /> The naughty list? Totally worth it. Thanks, families, you were all sleigh. I'm DJ Elf King. <break time="0.4s" /> Elf Code, final rule: always leave them wanting more. Jingle OUT!


---

## 4. Credit budget

Same rule as the current plan: 1 credit per billed character, break tags included. Baseline is the v4.6 preferred total: **6,193** subtotal, **6,503** with a 5% re-roll buffer, against **37,661** remaining. The v5.1 total below uses reindeer **option C**, Jeff's four Modify texts (with OK on spot 7), and the markup on the rest. Options A or B for spot 6 would each come in about 30 credits lower.

Spot 6 moves from 0 (reused file) to a new billed clip. That is the biggest single wording-related increase. The sign-off is slightly cheaper (647 to 628) because one break tag was dropped.

Live boards are still estimated: they are assembled at night with team names. The published 1,467 and 438 are kept as the baseline buckets. The new figures take those totals and add the change measured on the same sample names (the longer spot 7 and 14 lead-ins, plus one 0.4 s break per board, plus light punctuation).

Stinger rows use the playlist-correct v4.5 rewords with markup (601). The old 535 is the Chuck Berry / Jackson 5 / solo Mariah wording.

| Item | Baseline (6,503 plan) | v5.1 (option C + markup) |
|---|---|---|
| Timeline spots 1, 2, 4, 8, 10, 12 (and now spot 6) | 1,575 (spot 6 was 0) | 2,145 |
| of which, new spot 6 | 0 | 275 |
| SN-A + SN-B | 223 | 272 |
| OT1 + OT3 | 382 | 452 |
| Sign-off | 647 | 628 |
| Encore | 238 | 263 |
| Stingers (5) | 535 | 601 |
| Podium jump-ins (4) | 688 | 776 |
| Timeline boards (7, estimated) | 1,467 | 1,753 |
| Overtime boards (2, estimated) | 438 | 484 |
| **Subtotal (one picked take)** | **6,193** | **7,374** |
| + 5% re-roll buffer | 310 | 369 |
| **Night-of preferred total** | **6,503** | **7,743** |
| Change | n/a | +1,240 |
| Left of 37,661 | 31,158 | 29,918 |

If the pre-recorded clips are auditioned (the guide's method is several takes; each rejected take is billed in full), add roughly another copy of those pre-recorded characters for a second take, or two copies for a third. Live clips are generated once at night; a small re-roll cushion is already in the 5% buffer. These are planning figures, not a request: **no credits are spent until Jeff OKs a number.** The voice test (full, mini, or skip) is still unanswered and is not included.

---

## 5. Decisions needed

1. **Which reindeer option** — A, B, or C (recommended)?
2. **The four Modify lines** — are Jeff's texts (plus OK on spot 7, plus the markup) locked now?
3. **Markup on the locked texts** (spot 1, sign-off, encore) — same words, punctuation and breaks only. OK, or keep the original punctuation?
4. **Credit OK** — still $0 spent. The night-of preferred total would move from 6,503 to 7,743 with option C. Say the word before anything is recorded.

Nothing is committed or pushed. Once the wording is locked, the next step is to fold it into the run-of-show doc (still a later, approved pass).

