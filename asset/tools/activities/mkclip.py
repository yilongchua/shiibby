# mkclip.py <seed> pet:scene,... ; scenes use picks/<pet>_<scene>.png (hill uses hillA -> hillB)
import json,sys
from acts import *
R=json.load(open('refs2.json')); s0=int(sys.argv[1])
SIZE='keeps the same look, face, colours and size'
def text(k,s):
    a,w,l,food,sip=P[k]
    if s=='hill': return {'seal':'The {a} scoots quickly up the grassy hill on its belly, pushing with its front flippers, from the left foot of the hill to the very top, and stops on top, proud and happy.','penguin-3':'The {a} runs up the grassy hill with quick little waddling steps, flippers out for balance, from the left foot of the hill to the very top, and stops on top, proud and happy.'}.get(k,'The {a} runs up the grassy hill with quick lively steps, legs moving fast, from the left foot of the hill to the very top, and stops on top, proud and happy.')+' The hill never moves or changes.'
    if s=='eat':
        if k in DOG: return 'The {a} eats happily from the bowl, its muzzle dipping into the food and its jaw chewing again and again in an even rhythm, tail wagging gently. The bowl never moves.'
        if k in('penguin-3','seal'): return 'The {a} munches happily on the fish in its mouth, chewing and bobbing its head gently again and again in an even rhythm. The fish stays in its mouth.'
        if k=='capybara': return 'The {a} nibbles the watermelon slice with quick little bites, its cheeks and mouth chewing again and again in an even rhythm. The watermelon never moves.'
        return 'The {a} nibbles the carrot with very quick tiny bites, its cheeks and nose wiggling again and again in an even rhythm, holding the carrot still.'
    if s=='drink': return f'The {{a}} {sip} water from the bowl, its mouth and tongue dipping into the water again and again in an even rhythm, with small soft ripples on the water. The bowl never moves.'
    if s=='sleep': return 'The {a} is fast asleep under the blanket and breathes slowly and deeply, its body and the blanket rising and falling softly. Both eyes stay closed the whole time.'
    if s=='swing': return 'The {a} swings gently forward and backward on the swing, again and again in a smooth even rhythm like a pendulum. The seat and both ropes move together with the {a}, and the wooden bar at the top never moves. Its feet dangle happily.'
    if s=='tail' and k=='capybara': return SPIN
    if s=='tail':
        b={'capybara':'round bottom','penguin-3':'little tail feathers','seal':'tail flipper'}.get(k,'tail')
        return f'The playful {{a}} chases its own {b}: its head is turned back towards its {b} and it runs round and round on the spot in quick little circles, always just missing it, several full turns in an even rhythm, with a happy open mouth. Its back side is covered in plain, smooth, fluffy fur with no marks at all. All feet stay crisp and clearly drawn.'.replace('fluffy fur' if k in('seal','penguin-3') else '~','plain skin' if k=='seal' else 'soft feathers')
if __name__=='__main__':
    for q in sys.argv[2:]:
        k,ss=q.split(':'); a,w,l,*_=P[k]
        for s in ss.split(','):
            x,y=('hillA','hillB') if s=='hill' else (s,s)
            t=text(k,s).format(a=a)
            print(json.dumps({"name":f"{k}_{s}_{s0}","body":{"model":"minimax-h3","payload":{"mode":"first_last_frame","prompt":f"A minimalist cartoon sticker animation: one very cute {w} on a blank, empty, flat orchid magenta-pink paper backdrop. {t} The {a} {SIZE}. {l} The backdrop is the same single flat orchid magenta-pink colour in every frame, from the first to the last, and never changes colour. Fixed camera, one continuous shot.","first_frame_file":R[f'{k}_{x}'],"last_frame_file":R[f'{k}_{y}'],"seconds":5,"width":768,"height":768,"steps":8,"seed":s0}}}))
