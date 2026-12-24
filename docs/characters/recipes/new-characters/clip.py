# clip.py <seed> key[:clip,clip] ...
import json,sys
from chars import *
R=json.load(open('refs.json')); sm=sys.argv[1].endswith('s'); s=int(sys.argv[1].rstrip('s')); z='S' if sm else ''   # 9003s = 80 % size pictures
for q in sys.argv[2:]:
    k,_,cs=q.partition(':'); ch,_s=split(k); a,w,b,limbs,bg,_=CH[ch]; col='light blue' if bg=='blue' else 'orchid magenta-pink'; C=clips(ch)
    for c in (cs.split(',') if cs else C):
        x,y,t=C[c]
        print(json.dumps({"name":f"{k}_{c}_{s}{'s' if sm else ''}","body":{"model":"minimax-h3","payload":{"mode":"first_last_frame","prompt":f"A minimalist cartoon sticker animation: one very cute {w} on a blank, empty, flat {col} paper backdrop. {t.format(a=a)} The {a} keeps the same look, face, colours, size and position. {limbs} The backdrop is the same single flat {col} colour in every frame, from the first to the last, and never changes colour. Fixed camera, one continuous shot.","first_frame_file":R[f'{k}_{x}{z}'],"last_frame_file":R[f'{k}_{y}{z}'],"seconds":5,"width":768,"height":768,"steps":8,"seed":s}}}))
