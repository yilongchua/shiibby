# clip.py <seed> <char:clip> ...
import json,sys
V='/private/tmp/claude-501/s/787483157581/scratchpad/video/'; R=json.load(open(V+'refs.json'))
D={'shiba':('orange and white Shiba Inu','light blue'),'bernese':('black, white and brown Bernese Mountain Dog','orchid magenta-pink'),'border-collie':('black, white and brown Border Collie','orchid magenta-pink')}
C={
'idle':('idle','idle','The dog stands still and breathes gently, its chest and shoulders rising and falling. It blinks once quickly and its tail sways slowly. All four paws stay planted.'),
'walk':('walk','walk','The dog walks on the spot at a relaxed steady pace, its legs stepping in an even natural walking rhythm, with a small bounce in the body.'),
'run':('run','run','The dog runs on the spot at a fast steady gallop, its legs stretching out and gathering under the body again and again in an even rhythm, body bouncing lightly, tail streaming behind.'),
'dragged':('dragged','dragged','The dog hangs in the air as if gently held up by its back, its four legs dangling loose and limp and swinging softly like a pendulum, its worried eyes looking around. It does not walk. It stays in the air.'),
'falling':('falling','falling','The dog falls through the air, its four legs paddling quickly in a small panic, its floppy ears keep their hanging shape and only flap a little, eyes wide open. It stays in the centre of the picture, in the air.'),
'sit':('idle','wave','The standing dog sits down smoothly, then lifts its far front paw up beside its face, showing pink paw pads, and holds it there.'),
'wave':('wave','wave','The sitting dog waves its raised front paw from side to side in a friendly way, again and again, beside its face without covering it. The body stays seated.'),
'cute':('idle','cute','The standing dog sits down smoothly, then tilts its head to the side in a curious, adorable way and holds the tilt, blinking once.'),
'jump':('idle','jump','The standing dog crouches down low, then springs up and tucks its legs under its body in a happy little jump, and stays tucked in the air.'),
'toreview':('idle','review','The standing dog sits down smoothly, then lowers its head and looks down at the ground in front of it.'),
'review':('review','review','The sitting dog looks down at its own front paws, calm and thoughtful: its half-closed eyes move slowly from left to right and back, its head follows a little, and it gives one small nod. The dog is alone and nothing else appears. The body stays seated.'),
'toexpectant':('idle','expectant','The standing dog sits down smoothly, then lifts its head and looks up with wide open eyes.'),
'expectant':('expectant','expectant','The sitting dog looks up happily with wide open eyes, wags its tail from side to side and shifts slightly with excitement, mouth closed. The dog is alone and nothing else appears. The body stays seated.'),
}
s=int(sys.argv[1])
for q in sys.argv[2:]:
    c,k=q.split(':'); a,b,t=C[k]; dog,col=D[c]
    print(json.dumps({"name":f"{c}_{k}_{s}","body":{"model":"minimax-h3","payload":{"mode":"first_last_frame","prompt":f"A minimalist cartoon sticker animation: one {dog} on a blank, empty, flat {col} paper backdrop. {t} The dog keeps the same look, size and position, with exactly four legs and one tail. The backdrop is the same single flat {col} colour in every frame, from the first to the last, and never changes colour. Fixed camera, one continuous shot.","first_frame_file":R[f'{c}-{a}'],"last_frame_file":R[f'{c}-{b}'],"seconds":5,"width":768,"height":768,"steps":8,"seed":s}}}))
