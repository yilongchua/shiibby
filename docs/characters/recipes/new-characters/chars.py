# Shared descriptions. Design key = <char>-<seed>, e.g. seal-5003
BLUE=(110,165,235); PINK=(236,120,214)
CH={ # animal words, short clip words, body type, limbs clause, backdrop, height in frame px
'rabbit-plush':('rabbit','cocoa brown floppy-eared cartoon rabbit','sitter','Exactly two front legs, two back feet, two ears and one round tail.','blue',204),
'rabbit-simple':('rabbit','warm grey cartoon rabbit with one bent ear','biped','Exactly two arms, two feet, two ears and one round tail. One ear upright and one ear bent, as in the picture.','blue',208),
'capybara':('capybara','round caramel brown cartoon baby capybara with rosy cheeks','quad','Exactly four legs and no tail.','blue',186),
'penguin':('penguin chick','round slate blue and white cartoon penguin chick','biped','Exactly two flippers and two feet.','pink',190),
'seal':('baby seal','plump silver grey cartoon baby seal','seal','Exactly two front flippers and one tail flipper at the back.','pink',164),
'sleepy-giant':('creature','enormously round pastel pink cartoon baby bear-tapir','giant','Exactly two arms, two feet and one striped tail.','blue',208),
}
KEEP=" Keep the head, face, body shape, size, markings and every colour exactly as in the picture. {limbs} Same cartoon style, shading and outline. Facing right, whole {a} visible with space around it. Very cute. Plain flat bright green background, no shadow on the ground, no text, no props."
NEG="different animal, different face, changed colours, thin body, long body, human hand, fingers, extra legs, extra arms, extra ears, missing legs, two tails, facing left, ground shadow, floor, motion lines, speed lines, text, cropped, blurry, photorealistic, scary, angry"
S='The {a} stays in the same place and at the same size.'
POSE={
'sitter':{
'walk':'Change only the pose: the {a} is in the middle of a small gentle hop to the right, body leaning slightly forward, front paws lifted just off the ground, big back feet pushing off. Same expression.',
'run':'Change only the pose: the {a} is leaping to the right in a long happy bound, both front paws reaching forward and both back feet stretched out behind, all paws off the ground, ears swept back. Same expression.',
'wave':'Change only one front leg: the sitting {a} lifts one front paw up beside its cheek to wave hello, showing small pink paw pads, without covering the face. The other paw stays on the ground.',
'jump':'Change only the pose: the {a} hops straight up in the air, front paws tucked against its chest and back feet tucked under its belly, all paws off the ground with empty space below. Happy open smile.'},
'biped':{
'walk':'Change only the legs: the {a} is walking to the right in a small toddling step, one foot forward on the ground and the other foot lifted slightly behind. Same expression.',
'run':'Change only the pose: the {a} is running to the right, body leaning forward, one leg stretched forward and the other kicked back behind, both feet off the ground. Happy expression.',
'wave':'Change only one arm: the {a} raises one arm up high beside its head to wave hello, without covering the face. The other arm stays down.',
'jump':'Change only the pose: the {a} jumps straight up in the air, both feet tucked up under its body, both arms lifted a little, empty space below the feet. Happy open smile.'},
'quad':{
'walk':'Change only the legs: the {a} is in the middle of a relaxed walking step to the right: one front leg reaches forward, the other front leg is under the body, one back leg pushes backward and the other back leg steps forward. All four legs clearly visible.',
'run':'Change only the legs: the {a} is bounding along in a run, both front legs reaching forward and both back legs pushed out behind, all four feet off the ground with empty space below. Same expression.',
'wave':'Change only the pose: the {a} now sits on its bottom with its back legs folded and lifts one front leg up beside its cheek to wave hello with a round paw, without covering the face. The other front leg stays straight on the ground.',
'jump':'Change only the legs: the {a} hops in the air with its back level, all four short legs bent and tucked up under its belly, feet off the ground with empty space below. Happy smile.'},
'seal':{
'walk':'Change only the pose: the {a} is scooting forward to the right on its belly, chest pushed up high on both front flippers, body arched, tail flipper lifted a little. Same expression.',
'run':'Change only the pose: the {a} is sliding fast to the right on its round belly, head up, both front flippers swept back along its sides, tail flipper raised behind. Happy open smile.',
'wave':'Change only one flipper: the {a} raises one front flipper up beside its cheek to wave hello, without covering the face. The other flipper stays on the ground.',
'jump':'Change only the pose: the {a} bounces up in the air, body curved like a banana with the head and tail flipper both up, flippers spread out, empty space below. Happy open smile.'},
}
POSE['giant']=dict(POSE['biped'])
POSE['giant'].update({
'walk':'Change only the pose: the {a} is now standing up on its two short thick feet and plodding to the right, one foot forward on the ground and the other foot lifted slightly behind, big belly in front. Same sleepy eyes.',
'run':'Change only the pose: the {a} is now up on its two short thick feet and jogging to the right, body leaning forward, one foot forward and the other kicked back, big belly bouncing. Same sleepy face.',
'jump':'Change only the pose: the {a} hops up in the air, both short feet tucked up under its big belly, both arms lifted a little, empty space below. Happy smile.'})
COMMON={
'cute':'Change only the face and head: the {a} tilts its head a little to one side and gives a big happy smile with softly closed curved eyes and rosy pink cheeks. The body pose stays the same.',
'review':'Change only the head and eyes: the {a} lowers its head and looks down at the ground in front of it with half-closed eyelids, calm and thoughtful. The body pose stays the same.',
'expectant':'Change only the head and eyes: the {a} lifts its head and looks up to the upper right with wide open sparkling eyes and a hopeful open-mouthed smile. The body pose stays the same.',
'dragged':'Change only the limbs and eyes: the {a} is being held up in the air by its back. Its limbs hang down loosely and limp and touch nothing, with empty space below. Slightly worried wide open eyes, small wobbly mouth. No hand and no person.',
'falling':'Change only the limbs and eyes: the {a} drops through the air with its belly facing down, limbs spread out to the sides like a star, empty space below. Eyes wide open in surprise, small round open mouth.'}
for v in POSE.values(): v.update({k:t for k,t in COMMON.items() if k not in v})
# clips: first pose, last pose, text by body type
def clips(ch):
    a,_,b,_,_,_=CH[ch]
    go={'sitter':('hops on the spot in small gentle hops, again and again in an even rhythm','bounds on the spot in fast long hops, stretching out and gathering again in an even rhythm'),
        'biped':('walks on the spot with a cute side-to-side waddle in an even rhythm','runs on the spot with quick little steps in an even rhythm, body bouncing'),
        'quad':('walks on the spot at a relaxed steady pace, its legs stepping in an even rhythm','runs on the spot at a fast steady gallop, legs stretching out and gathering again in an even rhythm'),
        'seal':('scoots on the spot on its belly, pushing up with its front flippers and flopping down again in an even rhythm','slides on the spot on its belly, its body wobbling and tail flipper paddling quickly in an even rhythm'),
        'giant':('plods on the spot with slow heavy steps in an even rhythm, its big belly wobbling','jogs on the spot with heavy bouncing steps in an even rhythm, its big belly wobbling')}[b]
    limb={'seal':'flippers','biped':'arms and feet','giant':'arms and feet'}.get(b,'legs')
    paw={'seal':'front flipper','quad':'front paw','sitter':'front paw'}.get(b,'arm')
    calm={'giant':'breathes slowly and sleepily, its big round belly rising and falling'}.get(b,'breathes gently, its body rising and falling softly')
    return {
    'idle':('idle','idle',f'The {a} stays still and {calm}. It blinks once quickly.'),
    'walk':('walk','walk',f'The {a} {go[0]}.'),'run':('run','run',f'The {a} {go[1]}.'),
    'dragged':('dragged','dragged',f'The {a} hangs in the air as if gently held up by its back, its {limb} dangling loose and swinging softly, its worried eyes looking around. It stays in the air.'),
    'falling':('falling','falling',f'The {a} falls through the air, its {limb} paddling quickly in a small panic, eyes wide open. It stays in the centre of the picture, in the air.'),
    'sit':('idle','wave',f'The {a} raises its {paw} up beside its head and holds it there.'),
    'wave':('wave','wave',f'The {a} waves its raised {paw} in a friendly way with small gentle tilts of the hand, again and again. The raised {paw} stays out to the side, well away from the face, and both eyes are always visible. The body stays in place.'),
    'cute':('idle','cute',f'The {a} tilts its head to the side and breaks into a big happy smile with closed curved eyes and rosy cheeks, and holds it.'),
    'jump':('idle','jump',f'The {a} squashes down a little, then bounces straight up into a happy little jump and stays tucked in the air. The outline stays crisp and clear.'),
    'toreview':('idle','review',f'The {a} slightly tilts its head down and its eyelids half close as it looks at the ground. The movement is small and gentle, and the whole face stays visible.'),
    'review':('review','review',f'The {a} looks down, calm and thoughtful: its half-closed eyes move slowly from left to right and back, its head follows a little, and it gives one small nod. It is alone and nothing else appears.'),
    'toexpectant':('idle','expectant',f'The {a} lifts its head and looks up with wide open sparkling eyes.'),
    'expectant':('expectant','expectant',f'The {a} looks up happily with wide open eyes and wiggles and bounces slightly with excitement. It is alone and nothing else appears.')}
# Second wording fixes: "like a star" drew a star; quadrupeds need their legs counted
for b,v in POSE.items():
    limb={'quad':'all four short legs','sitter':'all four short legs','seal':'both front flippers'}.get(b,'both arms and both feet')
    v['falling']=f'Change only the limbs and eyes: the {{a}} is dropping through the air, {limb} stretched out and flailing, touching nothing, with empty space below. The body keeps its normal round shape. Eyes wide open in surprise, small round open mouth.'
POSE['quad']['dragged']='Change only the legs and eyes: the {a} is being gently held up in the air by its back, body level, back on top and belly below. All four short legs hang straight down below the belly, limp, touching nothing, with empty space below the feet. Slightly worried wide open eyes, small wobbly mouth. No hand and no person.'
POSE['quad']['wave']='The {a} lifts its far front leg off the ground and holds that paw up in front of its chest to the right of its face to wave hello. Only one front leg is still on the ground. Exactly four legs in total: one raised front leg, one front leg on the ground and two back legs. The cheek and face are not covered. Same expression.'
POSE['quad']['run']+=' No tail, smooth round bottom.'
POSE['seal']['dragged']='Change only the flippers and eyes: the {a} is being gently held up in the air by its back, both front flippers and the tail flipper hanging down limp, touching nothing, with empty space below. Slightly worried wide open eyes, small wobbly mouth. No hand and no person.'

# Third wording for the quadruped wave: name the near leg, and say the leg leaves the ground
POSE['quad']['wave']='The {a} raises its near front leg: that leg leaves the ground and its paw is held up in front of the chest, waving hello. The ground below the raised leg is empty. The other front leg and the back legs stay on the ground exactly as in the picture. The face is not covered. Smooth round bottom with no tail. Same expression.'

# Fourth round: penguin flippers grew fingers, dangling feet vanished, tummy creased, nose changed
POSE['biped']['falling']='Change only the arms, feet and eyes: the {a} is dropping through the air, body upright, both arms stretched up and out, both feet kicking below the body, touching nothing, with empty space below. The body keeps its normal round shape. Eyes wide open in surprise, small round open mouth.'
POSE['giant']['run']+=' The round tummy stays smooth with no creases.'
POSE['giant']['cute']=COMMON['cute']+' The nose keeps exactly the same shape and colour as in the picture.'
FLIP=' The flippers are smooth and rounded with no fingers. Both orange feet are clearly visible.'

# Swirl removed from the giant (too close to a toy bear line with tummy symbols): the tummy must stay plain
for p_ in POSE['giant']: POSE['giant'][p_]+=' The round cream tummy is plain with no marking on it.'

def pose_text(ch,p): return POSE[CH[ch][2]][p]+(EARS if ch=='rabbit-simple' else FLIP if ch=='penguin' else '')
def split(key): ch,seed=key.rsplit('-',1); return ch,seed

# Firmer wording after the first round (6001)
POSE['sitter']['run']='Change only the legs: the {a} is in the middle of a bouncy hop to the right, front paws reaching a little forward and big back feet pushed out behind, all paws off the ground. The body stays short, round and chunky and the big head stays the same size. Both long ears still hang down beside the face exactly as in the picture. Same expression.'
for b in ('biped','giant'):
    POSE[b]['dragged']='Change only the arms, feet and eyes: the {a} is being gently held up in the air by its back, body upright. Both arms hang down limp at its sides and both feet dangle straight down below the body, touching nothing, with empty space below. Slightly worried wide open eyes, small wobbly mouth. No hand and no person.'
EARS=' It has two ears only, the same two as in the picture: one ear standing straight up, and one ear whose tip is folded over. Do not add another ear.'
