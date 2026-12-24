# Shiba: measurements and movements

Draft, 2026-12-23. The first character to build. Style rules and the prompt are in
[character-assets.md](../character-assets.md).

![Shiba sizing guide](shiba-sizing.png)

The guide shows proportions only. It is not the character design.

## Canvas

Taken from how the app draws the pet today.

| Item | On screen (points) | In the image (pixels) |
|---|---|---|
| Frame | 200 x 200 | 400 x 400 |
| Ground line, under the feet | 24 from the bottom | y = 352 from the top |
| Centre of the body | Middle | x = 200 |
| Empty edge on every side | 8 | 16 |
| Working size before shrinking | | 768 x 768 or larger |

Every frame of every motion uses this same canvas. Only the body moves inside it.
Measure at 400 x 400 after clean-up; the AI models will not hit exact pixels.

## Body, standing

| Part | Pixels | Position |
|---|---|---|
| Whole dog | 220 wide x 200 tall | x 90 to 310, y 152 to 352 |
| Head, without ears | 92 wide x 84 tall | x 205 to 297, y 180 to 264 |
| Muzzle | Reaches 13 past the head | to x = 310 |
| Ears | 28 tall, 26 wide | Top at y = 152 |
| Eyes | 11 wide x 13 tall | y about 215 |
| Body | 110 long x 72 deep | x 125 to 235, y 240 to 312 |
| Legs, visible part | 40 tall, 20 wide | y 312 to 352 |
| Curled tail | 55 wide x 52 tall | x 90 to 145, y 200 to 252 |

Sitting: about 160 wide x 200 tall, still on the ground line. On screen the
standing Shiba is 110 x 100 points; today's pet is 124 x 98.

## Colours

| Part | Colour |
|---|---|
| Main coat | `#E08A3E` |
| Coat shadow | `#B9652A` |
| Coat highlight | `#F4AE68` |
| White areas | `#FFF6E9`, shadow `#E6D3BF` |
| Outline | `#6B3A1E`, 4 pixels |
| Eyes and nose | `#2B1B14`, white eye highlight |
| Inner ear, tongue | `#E9A08F` |

## Movements, frame by frame

All motions play at 12 frames per second and face right.
Total: **12 motions, 182 frames** (5 loops, 5 played once, 2 stills).

### Loops: the last frame must lead back into the first

| Motion | Frames | What happens |
|---|---|---|
| `idle` | 36 (3.0 s) | 1-18 chest rises 3 px; 19-36 falls back. Blink at 26-27. Tail tip sways 4 px. One ear flick at 10-12. Feet never move. |
| `walk` | 12 (1.0 s) | 1 front right and back left feet forward; 4 legs pass under the body; 7 opposite pair forward; 10 legs pass again. Body rises 4 px at 4 and 10. Head stays level. |
| `run` | 8 (0.67 s) | 1 back legs push off; 2-3 stretched, all feet off the ground; 4 front feet land; 5-6 legs gathered under the body; 7-8 back feet land. Leans forward 8 degrees, ears back. |
| `dragged` | 12 (1.0 s) | Hangs from the scruff, four legs limp. Swings 5 degrees left by 4 and 5 degrees right by 10. Tail uncurls slightly, eyes wide. |
| `falling` | 8 (0.67 s) | Legs spread wide, ears and tail blown upward. Paws paddle once: out at 1, in at 5. Eyes wide. |

### Played once: start and end on a pose that joins `idle`

| Motion | Frames | What happens |
|---|---|---|
| `cute` | 24 (2.0 s) | 1-4 sits; 5-10 head tilts 12 degrees left; 11-16 tilts right; 17-20 happy closed eyes; 21-24 stands. |
| `wave` | 18 (1.5 s) | 1-3 sits; 4-5 lifts the front paw; 6-14 three waves of 3 frames each; 15-16 lowers it; 17-18 stands. |
| `jump` | 12 (1.0 s) | 1-2 crouch; 3-4 stretch upward; 5-8 legs tucked, happy face; 9-10 legs reach down; 11-12 land and straighten. |
| `review` | 36 (3.0 s) | 1-4 sits; 5-8 looks down, eyes half closed; 9-28 eyes move side to side twice as if reading; 29-32 small nod; 33-36 stands. |
| `expectant` | 14 (1.2 s) | 1-3 sits; 4-5 head lifts and ears stand up; 6-11 fast tail wag, mouth open; 12-14 settles. |

`expectant` also repeats while chat is thinking. For that, replay frames 6-11
only, so the dog does not keep standing up and sitting down.

### Stills

| Motion | Frames | What it shows |
|---|---|---|
| `landed` | 1 | Low crouch, legs bent, ears down, eyes squeezed shut. The app adds the squash for 0.3 s. |
| `rising` | 1 | Legs tucked, looking up. The app shrinks and fades it over 0.4 s. |

## What the app does, so the artwork must not

| Movement | Done by the app |
|---|---|
| Moving across the screen | Walk 42, run 63 points per second |
| Height of the jump | Up to 34 points |
| Squash on landing, shrinking, fading | Yes |
| Facing left | Mirrors the image |
| Shadow on the ground | Yes (to be added) |

**Stopping the feet from sliding:** while a foot is on the ground it must move
backwards at the speed the app moves forwards: **7 pixels per frame** in `walk`
and **10.5** in `run`. If a clip does not match, adjust its playback speed. Arrow
keys can move the pet up to nine times faster, so the app should speed up the walk
too, or switch to `run`.

## Accept a motion only if

- Feet stay within 2 pixels of the ground line whenever they should touch it.
- Head size, markings and colours match the reference picture in every frame.
- The dog never touches the 16-pixel edge.
- Loops play ten times with no visible jump.
- It reads clearly at 60%, 100% and 180%, the app's size range. At 180% on a sharp
  screen, 400-pixel art is slightly enlarged; use 720-pixel frames if it looks soft.
