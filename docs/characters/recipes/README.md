# Picture recipes: what worked

One file per successful picture, with the full prompt, negative prompt, seed,
size, model version and the server's own settings. Failed pictures have no recipe;
the lessons from them are below.

| Recipe | Status | Seed | Size |
|---|---|---|---|
| [shiba-4](shiba-4.json) | chosen | 1003 | 1024x1024 |
| [bernese-1](bernese-1.json) | chosen | 1000 | 1024x1024 |
| [collie-v2-1](collie-v2-1.json) | good, not chosen | 3001 | 1024x1024 |
| [collie-v2-2](collie-v2-2.json) | good, not chosen | 3002 | 1024x1024 |
| [collie-v2-3](collie-v2-3.json) | good, not chosen | 3003 | 1024x1024 |
| [collie-v2-4](collie-v2-4.json) | chosen | 3004 | 1024x1024 |
| [bernese-v2-1](bernese-v2-1.json) | not chosen: head too big | 4001 | 1024x1024 |
| [bernese-v2-2](bernese-v2-2.json) | not chosen: head too big | 4002 | 1024x1024 |
| [bernese-v2-3](bernese-v2-3.json) | not chosen: head too big | 4003 | 1024x1024 |
| [bernese-v2-4](bernese-v2-4.json) | not chosen: head too big | 4004 | 1024x1024 |

## Settings, in plain words

All pictures used the same settings except the seed.

| Setting | Value | What it does |
|---|---|---|
| Model | Qwen-Image-2512, compressed (NVFP4) version | Draws the picture |
| Size | 1024 x 1024 | Detail; shrunk later for the app |
| Steps | 50 (server default) | How many passes it takes; more is slower |
| Guidance | 4.0 (server default) | How strictly it follows the prompt |
| Embedded guidance | 6.0 (server default) | Second guidance value reported by the server; not tested |
| Seed | Listed above | The starting point. Same recipe and seed should give nearly the same picture |
| Time | About 20 seconds each | |

Only the prompt and seed have been varied so far, so we do not yet know whether
other steps or guidance values would be better.

## What worked

The `bernese-v2` recipes are kept as a comparison, not as a target.

- **Naming the proportions strongly.** "Very big chunky round head", "head as large
  as the body" and "short thick legs" gave the chibi shape. "Big head, small body"
  alone gave realistic dogs for the Bernese and first Border Collie.
- **Starting with "Original chibi cartoon".** All eight second-round pictures had it.
- **"Smooth fur drawn as solid shapes with no individual hairs."** The first Shiba,
  made without this, had far too much fine fur.
- **Saying where the head goes.** "Facing right, head on the right side of the
  picture" worked 8 out of 8 times. "Facing right" alone worked 10 out of 12.
- **Placing each colour.** "Warm brown eyebrows, brown cheeks and brown on the legs".
- **"One fluffy tail"**, with "two tails, extra tail" in the negative prompt.
- **A plain green background**, which cut out cleanly.

## What did not work

| Problem | Seen in | Changed in the next round |
|---|---|---|
| Ground shadow, although the prompt said none | 8 of the first 12 | Added "drop shadow, ellipse under feet" to the negative prompt. Not reliable: 0 of 4 collies but 3 of 4 chunky Bernese still had one. Removed when cutting out instead |
| Too realistic beside the Shiba | First Bernese and collie sets | Stronger proportion words: fixed in all 8 |
| Facing left | Bernese 4, collie 4 | Said which side the head goes |
| Two tails | Collie 3 | Asked for one tail |
| Head far too big, out of proportion | All four `bernese-v2` | Went back to Bernese 1. "Head as large as the body" suited the collie but was too much for the Bernese |
| Winking | Bernese 3 | Added "both eyes open": 0 of 4 |

Several words changed at once between rounds, and each round was small. Treat these
as good leads, not proof.

## Poses: editing the approved picture

Made with Qwen-Image-Edit-2511, starting from the approved Shiba. 40 steps, guidance
4.0 (server defaults), about 43 seconds each.

| Recipe | Result |
|---|---|
| [shiba-walk-1](shiba-walk-1.json), [shiba-walk-2](shiba-walk-2.json) | Same dog, only the legs changed. Orange matches the original |
| [shiba-wave-6](shiba-wave-6.json), [shiba-wave-5](shiba-wave-5.json) | Face matches, orange close; raised paw came out brown |
| [shiba-wave-2](shiba-wave-2.json) | Very cheerful, but lighter orange and a smaller head |

**What worked:** "Change only the legs"; "keep the head, face, expression, ears and
head size exactly as they are"; "keep all fur colours unchanged from the picture".

**What did not work**

| Problem | Seen in | Lesson |
|---|---|---|
| Fur turned dark red | Wave 3 and 4 | Do not name colours when editing. "Deep red-orange, not lighter" was overdone |
| Human hand instead of a paw | Wave 3 and 4 | Say "round furry dog paw" and avoid "human hand, fingers" |
| Lighter fur, smaller head | Wave 1 and 2 | Asking for a "happy expression" changed the whole head |
| Brown paw | Wave 5 and 6 | Fix with a second small edit, or show the paw from the back |

## All 36 dog poses, scored

Scores are out of 5, judged by eye beside the approved picture. A pose needs 4 or more
on both. Idle is the approved picture itself, so it has no score.

**shiba**

| Pose | Looks like the original | Did what the prompt asked | Note |
|---|---|---|---|
| [walk](shiba-walk.json) | 5 | 5 | Only the legs changed |
| [run](shiba-run.json) | 5 | 5 | Leg-only wording; the first try stretched the body |
| [cute](shiba-cute.json) | 4 | 5 | Tilt works when ears are described as upright and pointed; mouth differs slightly |
| [wave](shiba-wave.json) | 5 | 5 | Second small edit on wave-6 to turn the brown paw white |
| [jump](shiba-jump.json) | 5 | 5 | Leg-only wording; the first try stood up like a person |
| [review](shiba-review.json) | 4 | 4 | Head lowered, eyes nearly closed |
| [expectant](shiba-expectant.json) | 4 | 5 | Looks up with open eyes |
| [dragged](shiba-dragged.json) | 5 | 5 | Limp dangling legs; naming the scruff made it hang by its tail or just stand |
| [falling](shiba-falling.json) | 5 | 4 | Legs dangle instead of spreading |
| [landed](shiba-landed.json) | 5 | 4 | A squat, not a very low crouch |
| [rising](shiba-rising.json) | 5 | 4 | One back paw sticks out a little |

**bernese**

| Pose | Looks like the original | Did what the prompt asked | Note |
|---|---|---|---|
| [walk](bernese-walk.json) | 5 | 5 | Only the legs changed |
| [run](bernese-run.json) | 5 | 5 | All paws off the ground |
| [cute](bernese-cute.json) | 4 | 5 | Prompts alone did not tilt the head. A sitting pose had its head rotated by hand (14 degrees to the left), then this edit tidied the join. Outline slightly heavier than the original |
| [wave](bernese-wave.json) | 5 | 5 | Second small edit to turn the raised paw white |
| [jump](bernese-jump.json) | 5 | 4 | Front legs tucked; back legs hang instead of tucking |
| [review](bernese-review.json) | 4 | 4 | Head lowered; head slightly larger than the original |
| [expectant](bernese-expectant.json) | 4 | 5 | Looks up with open eyes; head slightly smaller |
| [dragged](bernese-dragged.json) | 5 | 5 | Limp dangling legs, worried eyes |
| [falling](bernese-falling.json) | 5 | 4 | Legs dangle instead of spreading |
| [landed](bernese-landed.json) | 5 | 4 | A squat, not a very low crouch |
| [rising](bernese-rising.json) | 5 | 4 | Legs folded; one back paw shows from the side |

**border-collie**

| Pose | Looks like the original | Did what the prompt asked | Note |
|---|---|---|---|
| [walk](border-collie-walk.json) | 5 | 5 | Only the legs changed |
| [run](border-collie-run.json) | 5 | 5 | All paws off the ground |
| [cute](border-collie-cute.json) | 4 | 5 | Prompts alone did not tilt the head. A sitting pose had its head rotated by hand (18 degrees to the right), then this edit tidied the join. Outline slightly heavier than the original |
| [wave](border-collie-wave.json) | 5 | 5 | Second small edit shrank the raised paw but put pink spots on the other feet, so everything below y=790 comes from wave-before-paw-fix.jpg (40 px blend) |
| [jump](border-collie-jump.json) | 5 | 5 | All paws off the ground, front legs tucked |
| [review](border-collie-review.json) | 5 | 5 | Head lowered, half-closed eyes |
| [expectant](border-collie-expectant.json) | 5 | 5 | Looks up with open eyes |
| [dragged](border-collie-dragged.json) | 4 | 5 | Limp dangling legs; drawn slightly smaller than the original |
| [falling](border-collie-falling.json) | 5 | 4 | Legs out front and back, not fully spread |
| [landed](border-collie-landed.json) | 5 | 4 | A squat, not a very low crouch |
| [rising](border-collie-rising.json) | 5 | 4 | Legs folded; one back paw shows from the side |

### What the redos taught us

| Problem | Lesson |
|---|---|
| Body stretched or stood up like a person (run, jump) | Start with "Change only the legs" and say the body stays short and chunky |
| Dog hung by its tail, or just stood there (dragged) | Do not mention the scruff. Describe limp legs, drooping paws and empty space below |
| Dog fell upside down (falling) | Say "back on top, belly facing the ground" |
| Ears folded (cute, Shiba) | Do not say "one ear lower". Say the ears stay upright and pointed |
| Head would not tilt (cute, Bernese and Border Collie) | Rotate the head by hand 14 to 18 degrees, then ask for the join to be tidied |
| A paw-only edit put pink spots on the other feet | Zoom in after every edit; join in the clean part of the earlier picture |

## Animation: MiniMax H3

Recipes: `<dog>-<movement>-video.json`, ten for each of the three dogs. Each lists the prompts, the settings,
the frames used and the tries that failed.
The first/last-frame version fits best: it keeps the approved dog in every frame.
The reference version was tested with the wrong model file loaded, so it is not judged yet.

| Problem | Lesson |
|---|---|
| Green background turned into houses, gardens and rooms (7 of 7 clips) | Do not use green or say "green screen". Flat blue or grey, called a "paper backdrop", stayed plain in all 6 clips |
| Waving paw covered the face | Start and end the clip on the approved wave pose |
| One clip could not sit, wave and stand well | Make "sit" and "wave" separately, then play "sit" backwards to stand up |
| Eyes stayed shut for about 1.5 s | Drop most of the closed-eye frames |
| Clips are 5 s, motions are shorter | Search for the two most alike moments and cut there. The walk repeats every 22 source frames |
| Background changed colour part-way (15 clips, all on pink) | Mostly down to the seed. With the same wording, seed 9003 stayed plain in 9 of 9 pink clips and seed 9002 in 1 of 9. Make two seeds and keep the better one |
| Dark dogs have blue in their fur outlines | Use flat pink (236,120,214) for them, and blue (110,165,235) for orange dogs |
| "Reading something" added a book; "waiting for a treat" made treats fall | H3 draws what is named. Describe only the body, and add "The dog is alone and nothing else appears" |
| Shiba's tail uncurled when told to stream or wag | Say "Its tail stays tightly curled in a round spiral the whole time" |
| Floppy or folded ears turned pointy | Say the ears keep their shape. "Ears alert" and "ears fluttering upward" cause it |
| Light rim around the cut-out dog | Remove the background colour from half-clear pixels, then trim the faintest 27% of the edge |
