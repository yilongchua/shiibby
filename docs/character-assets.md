# Character artwork: style, motions and file list

Current app roster and local folder names (checked 2026-12-24):

| App name | Folder / skin ID |
|---|---|
| Shibby | `shibby` |
| Bernese | `bernese` |
| Border Collie | `border-collie` |
| Carrot | `carrot` |
| Bunny | `bunny` |
| Capybara | `capybara` |
| Penguin 3 | `penguin-3` |
| Seal | `seal` |

The app loads these IDs from `artwork-h3/<id>/motions.json` and the numbered
motion folders. Saved IDs from older builds are migrated: `shiba` → `shibby`,
`rabbit-plush-2` → `carrot`, `rabbit-simple-2` → `bunny`. Full-resolution artwork
remains local and is excluded from git because MiniMax H3 distribution is
restricted; `scripts/build.sh` includes it only in a local build. The obsolete
`artwork-h3/removed/` archive and stale root previews (`all-20-pets.png`,
`all-six-movements.png`, `all-three.mp4`, `pet-tab-cocoa.png`) were moved to
Finder Trash. Per-pet `source/` and `preview.mp4` files remain as provenance,
not runtime resources.

The sections below preserve the original design and generation notes; counts
and proposed names there are historical, not the current app roster.

## Historical generation targets (not current app inventory)

| | Per character | Nine-character plan |
|---|---|---|
| Reference picture | 1 | 9 |
| Starting poses | 12 | 108 |
| Video clips to generate | 10 | 90 |
| **Finished motion files in the original plan** | **12** | **108** |

These were planning counts; the current app roster and runtime folders are listed above.

## Motions

Lengths match the app's current timing. Frames assume 12 per second.

| # | Motion | When it plays | Type | Length | Frames | What the picture shows |
|---|---|---|---|---|---|---|
| 1 | `idle` | Most of the time | Loop | 3.0 s | 36 | Standing, gentle breathing, one blink, small tail or ear movement |
| 2 | `walk` | Strolling | Loop | 1.0 s | 12 | Relaxed walk on the spot, side view |
| 3 | `run` | Running to the menu bar | Loop | 0.7 s | 8 | Fast run on the spot, leaning forward |
| 4 | `cute` | Now and then | Once | 2.0 s | 24 | Sits, big eyes, tilts head side to side |
| 5 | `wave` | When clicked | Once | 1.5 s | 18 | Sits and waves one paw |
| 6 | `jump` | Leaping, double jump | Once | 1.0 s | 12 | Crouch, stretch, tuck; stays in place in the picture |
| 7 | `review` | Now and then | Once | 3.0 s | 36 | Sits, looks down with half-closed eyes as if reading |
| 8 | `expectant` | When petted, or while chat is thinking | Once, repeats for chat | 1.2 s | 14 | Sits, looks up, ears raised, happy |
| 9 | `dragged` | Held by the mouse | Loop | 1.0 s | 12 | Hangs from the scruff, limbs dangling, surprised |
| 10 | `falling` | Dropped or thrown | Loop | 0.7 s | 8 | Limbs spread, ears up, wide eyes |
| 11 | `landed` | On landing | Still | 0.3 s | 1 | Low crouch; the app adds the squash |
| 12 | `rising` | Shrinking into the menu bar | Still | 0.4 s | 1 | Tucked up, looking upward; the app shrinks it |

That is 182 frames per character. Sleeping came later, as one of the activities below.

### Activities (added 2026-12-24)

Six optional motions with their prop drawn into the picture. A pet offers only the
ones its folder contains.

| Motion | Type | Plays for | Notes |
|---|---|---|---|
| `eat` | Loop | 9 s | Food differs by pet: Shibby bone biscuits, Bernese a meat bone, Border Collie kibble, Carrot and Bunny a carrot, Capybara watermelon, Penguin 3 and Seal a fish |
| `drink` | Loop | 7 s | White water bowl |
| `sleep` | Loop | 60 s | Yellow spotted blanket |
| `swing` | Loop | 14 s | 24 frames per second; the others use 12 |
| `hill` | Once | 5 s | The same hill for every pet; the pet hops off the top |
| `tail` | Loop | 5 s | Spins on the spot |

Three extra `motions.json` fields: `canvas` is the picture size in 200-point canvases
(1 to 3, grown around the feet); `exit` is where the pet leaves the scene, in
points right of and above its feet. `reach` is the furthest the pictures extend behind
and in front of the pet's middle, so the whole movement stays on screen.

How they are made: a pose picture per scene (Qwen-Image-Edit-2511), then a 5-second
MiniMax H3 clip with that pose as first and last frame. The hill uses two pictures,
at the foot and on the top. The background is flat pink (236, 120, 214), since green
would remove the hill. The scripts are in `artwork-h3/tools/activities/` (local only).

## Style sheet: the same for every picture

**Style (chosen 2026-12-23): 2D animation with 3D depth.** Characters are drawn
and move like a 2D cartoon, with shading that makes them look rounded: soft
shadows on the body, a gentle highlight, and light always from the upper left.
Use a thin, darker-coloured outline rather than a heavy black one. It should not
look like a full 3D render or a plastic toy.

There are two kinds of shadow, made differently:

- **On the character** (under the chin, belly and legs): part of the artwork.
- **On the ground** (a soft oval under the feet): drawn by the app, never in the
  artwork. The app can then shrink and fade it when the character jumps, and
  hide it while dragged. A shadow in the artwork would also spoil background
  removal.

| Rule | Setting |
|---|---|
| Shape | About 2.5 heads tall, large eyes, simple paws |
| View | Side or three-quarter view, always facing **right**; the app flips it |
| Camera | Fixed; no zoom, pan or cuts |
| Position | Whole body in frame, feet on the same line, same size every time |
| Movement | On the spot; the app moves the character across the screen |
| Background | One flat colour not used by the character (green, or magenta for a green character) |
| Light | From the upper left; the same in every picture |
| Leave out | Ground shadow, floor, props, text, sound, other characters |
| Design | Original only, not resembling existing cartoon or brand characters |

**Base prompt**

> Original 2D animated cartoon [CHARACTER] with soft 3D depth, rounded forms,
> smooth shading and gentle highlights, light from the upper left, thin
> darker-coloured outline, big head, small body, large expressive eyes, full
> body, side three-quarter view facing right, feet on one level line, centred,
> plain solid [KEY COLOUR] background, no ground shadow, no text, no props, not
> a photorealistic or plastic 3D render.

**Added for video**

> The character [MOTION] on the spot. Camera completely still. The body stays
> centred and the same size. Lighting does not change. The background stays one
> flat colour. No cuts.

## Characters

### First three (chosen 2026-12-23)

Body and coat details follow the Royal Kennel Club breed standards. Items marked
* are design choices, not from the standard.

| | `shiba` | `bernese` | `border-collie` |
|---|---|---|---|
| Breed | [Shiba Inu](https://www.royalkennelclub.com/breed-standards/utility/japanese-shiba-inu) | [Bernese Mountain Dog](https://www.royalkennelclub.com/breed-standards/working/bernese-mountain-dog) | [Border Collie](https://www.royalkennelclub.com/breed-standards/pastoral/border-collie) |
| Build | Small, sturdy, compact | Large, broad, heavy | Medium, lean, athletic |
| Coat | Short and dense | Long, silky, slight wave | Moderately long, with a mane |
| Colours | Red-orange; white cheeks, chest, belly and inner legs | Jet black; rust cheeks, eyebrows and legs; white face stripe, chest and paws | Black; white face stripe*, collar*, chest*, paws* and tail tip* |
| Ears | Small, upright, tilted forward | Triangular, hanging flat | Half upright, tips folded* |
| Tail | Thick, curled over the back | Bushy, hanging low, never curled | Long, low, with an upward swirl at the tip |
| Eyes | Small, dark brown, almond | Dark brown, almond | Brown, oval, alert |
| Personality* | Smug and cheeky | Gentle and sleepy | Bright and eager |

**Keeping them apart at small size:** the Bernese and Border Collie are both
mostly black and white. Make the Bernese bulky with hanging ears and strong rust
markings. Keep the Border Collie slim, with raised ears and no rust.

Black coats can disappear on a dark desktop. Use dark blue-grey shading and a
lighter edge along the back so the shape stays visible.

**Test prompts.** Put each description in place of [CHARACTER] in the base
prompt, with bright green as the background:

- **Shiba:** `Shiba Inu dog, compact sturdy body, short dense red-orange coat,
  white cheeks, chest, belly and inner legs, small upright triangular ears, thick
  fluffy tail curled over the back, dark brown almond eyes, slightly smug smile`
- **Bernese:** `Bernese Mountain Dog, large broad heavy body, long silky jet
  black coat with blue-grey highlights, rust-brown eyebrows, cheeks and legs,
  white stripe down the face, white chest and paws, triangular ears hanging flat,
  bushy tail hanging low, gentle sleepy expression`
- **Border Collie:** `Border Collie dog, slim athletic body, medium-long black
  coat with blue-grey highlights, white stripe down the face, white collar, chest,
  paws and tail tip, no brown markings, half-upright ears with folded tips, long
  low tail with an upward swirl, bright eager expression`

**First test:** four pictures of each dog, 12 in total. Pick one of each as its
reference picture before making any poses.

**Results (2026-12-23):** all three dogs are chosen: Shiba 4, Bernese 1 and tricolour
Border Collie 4 (`collie-v2-4`). Clean cut-outs are in `characters/reference/`. The
collie has brown markings and a chunky head, replacing the slim black and white design
above. A chunkier Bernese was tried and rejected because its head was too big. Exact
prompts, settings and lessons: [picture recipes](characters/recipes/README.md).

### Bunny and Carrot (current app names; original design notes)

These two original rabbit designs are in the current app. `bunny` is the simple
rabbit and `carrot` is the plush rabbit; the old IDs were `rabbit-simple-2` and
`rabbit-plush-2` respectively. Both must remain original and not recognisable as
any existing character.

| | `bunny` | `carrot` |
|---|---|---|
| Inspired by | Miffy: few details, rounded shapes, calm | Jellycat Bashful Bunny: long floppy ears, very soft fur |
| Colours | Warm grey, cream belly | Cocoa brown, cream muzzle and feet |
| Ears | Medium, upright, one tip slightly bent | Long and hanging, with a dark tip on each |
| Face | Oval eyes, small pink nose, soft cheeks | Large round eyes, brown nose, small tuft on the forehead |
| Body | Smooth and rounded, short coat, visible paws and tail | Fluffy and pear-shaped, big feet |
| Personality | Calm and curious | Shy and sleepy |

- **Simple:** `original rabbit, smooth rounded body, short warm grey coat, cream
  belly, medium upright ears with one tip slightly bent, oval dark eyes, small
  pink nose, soft cheeks, small paws, round tail, minimal details, calm curious
  expression, no clothes`
- **Plush:** `original rabbit, fluffy pear-shaped body, very soft cocoa brown fur,
  cream muzzle and big cream feet, long hanging ears with dark tips, large round
  dark eyes, brown nose, small fur tuft on forehead, shy sleepy expression, no
  clothes, living cartoon animal, not a stuffed toy`

If a result looks like Miffy or a Jellycat toy, reject it and change the design.

### Sizes

Standing size, so the characters look right beside each other. Frames are 400 x
400 pixels for all; one point on screen is two pixels.

| Character | On screen (points, wide x tall) | In the image (pixels) |
|---|---|---|
| Shiba Inu | 110 x 100 | 220 x 200 |
| Bernese Mountain Dog | 130 x 112 | 260 x 224 |
| Border Collie | 128 x 104 | 256 x 208 |
| Bunny (simple rabbit, with ears) | 84 x 112 | 168 x 224 |
| Carrot (plush rabbit) | 90 x 100 | 180 x 200 |

Full measurements and frame-by-frame movement notes: [Shiba](characters/shiba.md)
(original design reference). These dimensions are reference targets; the active
runtime roster and folder IDs are listed at the top. Rabbits hop for `walk` and
`run`.

### Reference links

For looking at only. Do not copy these pictures or feed them to a model. The
breed standards were read; the other pages were found by search and their
pictures have not been viewed.

| Character | Look and proportions | Drawing or product reference |
|---|---|---|
| Shiba Inu | [Breed standard](https://www.royalkennelclub.com/breed-standards/utility/japanese-shiba-inu) | [Drawing guide](https://howtodrawforkids.com/?p=47840) |
| Bernese Mountain Dog | [Breed standard](https://www.royalkennelclub.com/breed-standards/working/bernese-mountain-dog) | No good cartoon found yet |
| Border Collie | [Breed standard](https://www.royalkennelclub.com/breed-standards/pastoral/border-collie) | [Drawing guide](https://howtodrawforkids.com/?p=39289), [clipart](https://www.kuraplan.com/free-images/animal_dog_border_collie--9af81dc9-4a50-45fb-b5c6-1f1d1380b997) |
| Simple rabbit | [About Miffy](https://www.miffy.com/about-miffy) | [Miffy usage information](https://miffy.com/commercial-information) (rights managed by Mercis bv) |
| Plush rabbit | [Jellycat Bashful Bunny](https://www.jellycat.com/bashful-blush-bunny-bas3blu/) | [Other colours](https://jellycat.com/bashful-bunny-comforters/) |

### Remaining four

Not chosen yet. Earlier suggestions were a cat, fox, bear, panda, penguin and
frog. Today's hand-drawn `shiibby` and `midnight` stay in the app as
they are until the new artwork replaces them.

## How each motion is made

1. **Reference:** generate the character with Qwen-Image-2512. Approve it first.
2. **Poses:** make the 12 starting poses from that reference with
   Qwen-Image-Edit-2511, which is built for keeping a character consistent.
3. **Video:** animate 10 of the poses with MiniMax H3, using the pose as the
   first frame. For loops, also try it as the last frame. H3 makes clips of 4 to
   15 seconds at 24 frames per second, so cut out the best part.
4. **Clean up:** remove the background, line up the feet, match the size, reduce
   to 12 frames per second and close the loop.
5. **Check:** view it at real size on light and dark desktops.

## Files

Save each motion as transparent images packed into one sheet, not as a GIF.
GIFs allow only 256 colours and have no soft transparency, so edges look jagged.
GIF copies are useful for reviewing.

```
assets/characters/<id>/
  character.json     name, size, feet position, frames and speed per motion
  thumbnail.png
  idle.png  walk.png  run.png  cute.png  wave.png  jump.png
  review.png  expectant.png  dragged.png  falling.png  landed.png  rising.png
```

Frames are 400 x 400 pixels. All 182 loaded together would use about 116 MB,
more than the app's 50 MB target, so load only the current motion plus `idle`.
Added characters use the same layout. Only `idle` is required.

## Where the artwork is made

Checked 2026-12-23: our own AI server already has every model needed for the
pilot, so nothing has to be downloaded. Its records show Qwen-Image-2512 taking 12
to 59 seconds per picture, and MiniMax H3 taking 108 seconds for a 5-second clip.
Both have since been used for the first three characters.

- Artwork and the chat model do not fit in graphics memory together, so they must
  take turns. Shiibby's server chat is unavailable while artwork is being made.
- **Video model: MiniMax H3**, chosen on 2026-12-23. Its first/last-frame version works
  through the server's job queue, at about 60 seconds per 5-second clip. All ten
  movements are animated for the Shiba, Bernese and Border Collie (2026-12-24); landed
  and rising stay single pictures. See [the recipes](characters/recipes/README.md).
  The app is for internal use in Singapore only. Keep the H3 clips and frames
  (`artwork-h3/`) out of this public repository. Wan 2.2 (Apache 2.0) remains the fallback.

## Risks to settle in the pilot

| Risk | What to do |
|---|---|
| **MiniMax H3 licence.** The downloadable version excludes the US, EU, UK and South Korea, and its terms also bar using or sharing the *results* there. This repository is public. | Settled for internal use: everyone using the app is in Singapore (confirmed 2026-12-24), so the shared zip includes the pets. Keep the artwork out of this public repository, and check again before sharing with anyone in the excluded places. MiniMax's paid online service may have different terms; not checked. |
| H3 may be slow or unreliable on a Mac. MiniMax's site mentions Mac support, with 128 GB of memory recommended. This Mac has an M3 Max with 128 GB. | Time one clip before planning the rest. |
| The character changes between motions | Always work from the approved reference; reject drift |
| Loops may not join up; using one image as first and last frame is not documented | Test with `idle` and `walk` |
| H3 is not documented as producing transparent video | Use a flat background colour and remove it |
| Soft shading flickers, or picks up colour from the background | Compare frames side by side; try a neutral background colour if tinting shows |
| Walking feet appear to slide | Match playback speed to the app's walking speed |

If H3 is used through its paid service instead, published prices of about $0.08
per second suggest roughly $36 for 90 five-second clips, before retries. Check
the current price first.

## Order

1. Test the three dogs with Qwen-Image-2512 and approve one reference picture of each.
2. **Pilot:** one character with `idle`, `walk` and `wave`, running in the app.
3. Finish that character's other nine motions.
4. Make the other two dogs and the two rabbits, then choose and make the last four.
