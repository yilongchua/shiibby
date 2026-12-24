# hill.py : one shared hill, pet at its left foot (hillA) and standing on top (hillB)
import json,sys
from PIL import Image
from key import cut,solid
from scene import IDS,PINK
h=cut(Image.open('pose/hill_7104.jpg')); h=h.crop(solid(h))
w,q=h.size; h=h.crop((0,0,w,round(q*.835))).resize((800,230),Image.LANCZOS); h.save('design/hill.png')
GY=800; X0=204; TOP=GY-h.height; info={}
A=h.getchannel('A')
def surf(x):   # y of the grass at picture x
    c=x-X0
    if not 0<=c<h.width: return GY
    col=[A.getpixel((c,y))>128 for y in range(h.height)]
    return TOP+(col.index(True) if True in col else h.height)
if __name__=='__main__':
    for k in IDS:
        d=Image.open(f'design/{k}.png'); z=min(.33*1024/d.height,.40*1024/d.width); d=d.resize((round(d.width*z),round(d.height*z)),Image.LANCZOS)
        for s,cx,ang in (('A',178,0),('B',604,0)):
            o=Image.new('RGBA',(1024,1024),PINK+(255,)); o.alpha_composite(h,(X0,TOP)); e=d.rotate(ang,expand=True,resample=Image.BICUBIC); bb=solid(e); e=e.crop(bb)
            y=GY if s=='A' else TOP+12
            o.alpha_composite(e,(round(cx-e.width/2),round(y-e.height))); o.convert('RGB').save(f'in/{k}_hill{s}.png')
        info[k]={'cx0':178,'cx1':604,'y0':GY,'y1':TOP+12,'h':d.height}
    json.dump(info,open('hill.json','w'))
