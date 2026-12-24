# New characters: how they were made

Internal use only. All of these are our own characters, with their own names, shapes and colours.
No picture or name of an existing character goes into a prompt, and a design that comes out looking like one is dropped.

## Steps

1. Design: `qwen-image-2512` on plain green (`jobs.py`).
2. Nine poses per design: `qwen-image-edit-2511-nvfp4`, about 43 s each (`pose.py`).
3. Put each pose on a blue or pink backdrop (`prep.py`): blue for rabbits, capybara and Snoozy, pink for penguin and seal.
4. Thirteen clips per design: `minimax-h3`, first and last frame given, 5 s, 768 px, 8 steps, about 60 s each (`clip.py`).
5. Choose clips (`pick.py`), then cut out frames and write `motions.json` (`make.py`).
6. `scripts/build.sh` puts smaller copies of the pictures in the app (`scripts/shrink-artwork.py`, about a fifth of the size).

## Designs and seeds in the app

| Pet | Design seed | Clips that did not use seed 9003 |
|---|---|---|
| Cocoa | 5002 | none |
| Pebble | 5002 | jump 9001, toexpectant 9001 |
| Capybara | 5101 | toreview 9001 |
| Penguin | 5003 | none; wave uses frames 72-83 only |
| Seal | 5003 | none; walk, run, sit, wave, jump at 80 % size |
| Snoozy | 5102 | wave 9002, jump 9001; tummy swirl removed afterwards (`plain.py`) |
| Cocoa 2 | 5001 | none; run loops one bound (start 17, length 10) |
| Pebble 2 | 5001 | run 9001 (start 74, length 12), jump 9001; smeared wave frames 4 and 38 replaced by their neighbours |
| Capybara 2 | 5102 | toreview 9001, review 9001, from a redrawn softer "looking down" pose (seed 6111) |
| Penguin 2 | 5001 | none |
| Snoozy 2 | 5104, swirl removed (edit seed 6101) | none; sparkle over the eyes in excited frames 9 and 44 replaced by their neighbours |
| Cocoa 3 | 5004 | none; "picked up" pose redrawn (seed 6212) |
| Pebble 3 | 5003 | jump 9001; run loops one stride (start 72, length 14) |
| Capybara 3 | 5105 | none |
| Penguin 3 | 5002 | none; "looking down" pose redrawn to keep the tuft (seed 6211). The tuft grows a little there, and the yellow chest fades in excited |
| Seal 3 | 5004 | none; walk, run, sit, wave, jump, dragged, falling at 80 % size |
| Seal 2 | 5002 | none; walk, run, sit, wave, jump, dragged, falling at 80 % size |

Removed from the app on 2026-12-24: Cocoa, Cocoa 3, Pebble, Pebble 3, Capybara 2, Capybara 3, Penguin, Penguin 2, Seal 2, Seal 3, Snoozy and Snoozy 2. Their recipes stay here for reference. In the app, Cocoa 2 is now called Carrot and Pebble 2 is called Bunny.

## What works

- Seed 9003 kept the backdrop plain in every clip. On pink, 9001 and 9002 changed it; on blue they were fine.
- Wave: "small gentle tilts of the hand", arm "well away from the face, and both eyes are always visible".
- Jump: "squashes down a little, then bounces straight up", "the outline stays crisp and clear".
- Looking down: "slightly tilts its head down and its eyelids half close", "small and gentle". For the still pose, ask for
  "a small sweet smile" and "relaxed raised eyebrows", and put "frown, grumpy, smug" in the negative prompt.
- Wide characters (the seal): make the clip from 80 % size pictures, or the tail and flippers are cut off.

## What does not

- "Like a star" drew a star. Say which limbs stretch, and in which direction.
- "Waves from side to side" moved the arm across the eyes.
- "Crouches down low, then springs up" smeared the body halfway.
- "Lowers its head" made the capybara look grumpy and added crumbs on the ground.
- A four-legged wave needs the near leg named and "the ground below the raised leg is empty", or a fifth leg appears.
- Without "no fingers", penguin flippers grow fingers. Without "two ears only", Pebble grows a third ear.
- A symbol on a pink bear's tummy looks like a known toy line. Snoozy's tummy is plain for that reason.

## Checks before a pet goes in

- A run clip can stand still for its first half. The automatic loop then picks the still part: set `start` and `len` by hand.
- Enlarge the frames where an arm goes up and comes down: one frame there can be a smear.
- Look at ten frames of every clip next to the design: same face, limbs, colours, plain backdrop.
- Enlarge the run frames: fast movement can leave grey scraps by the feet that small sheets hide.
- Nothing below the ground line or touching the edge (`make.py` prints this).
- Send pose jobs only when no clips are waiting: the server runs them first and the clips are delayed.
