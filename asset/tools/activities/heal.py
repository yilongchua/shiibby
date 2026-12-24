# heal.py: fills the marked spots (contact-sheet points from dots.py) from the fur around them
import json,shutil,os
from PIL import Image,ImageDraw,ImageFilter
B=json.load(open('dots.json'))
P={'shibby':{6:(1224,119),7:(1485,120),8:(1746,125),9:(164,358),16:(1674,349),17:(90,578),18:(353,583),19:(614,587),27:(522,807),28:(780,808),29:(1040,813),30:(1303,817)},
 'capybara':{1:(144,150),2:(408,148),14:(1224,381),15:(1481,381),16:(1753,381),25:(74,841),26:(328,840)}}
for k,T in P.items():
    shutil.rmtree(f'out/{k}/tail',ignore_errors=True); shutil.copytree(f'r9131/{k}/tail',f'out/{k}/tail'); shutil.copy(f'r9131/{k}/tail.json',f'out/{k}/tail.json')
    S=[]
    for n,(X,Y) in T.items():
        x=(X%230)*300/230+50; y=(Y%230)*300/230+95; p=f'out/{k}/tail/{n:02d}.png'; im=Image.open(p).convert('RGBA'); px=im.load()
        c=[b for b in B[f'{k}/{n:02d}.png'] if b[0]-4<=x<=b[2]+4 and b[1]-4<=y<=b[3]+4]; assert c,(k,n)
        b=min(c,key=lambda b:abs((b[0]+b[2])/2-x)+abs((b[1]+b[3])/2-y)); cx,cy=(b[0]+b[2])/2,(b[1]+b[3])/2; rx,ry=(b[2]-b[0])/2+4,(b[3]-b[1])/2+(9 if (k,n)==('capybara',26) else 4)
        ring=[]
        for v in range(int(cy-ry-5),int(cy+ry+6)):
            for u in range(int(cx-rx-5),int(cx+rx+6)):
                e=((u-cx)/rx)**2+((v-cy)/ry)**2
                if 1<e<1.9 and px[u,v][3]>250: ring.append((u,v,px[u,v]))
        m=sorted(sum(r[2][:3]) for r in ring)[len(ring)//3]; ring=[r for r in ring if sum(r[2][:3])>=m]   # skip outline pixels
        f=im.copy(); fp=f.load(); M=Image.new('L',im.size,0); ImageDraw.Draw(M).ellipse((cx-rx,cy-ry,cx+rx,cy+ry),fill=255); mp=M.load()
        for v in range(int(cy-ry-2),int(cy+ry+3)):
            for u in range(int(cx-rx-2),int(cx+rx+3)):
                w=[1/((u-a)**2+(v-d)**2+1)**1.5 for a,d,_ in ring]; t=sum(w); fp[u,v]=tuple(round(sum(q*r[2][i] for q,r in zip(w,ring))/t) for i in range(3))+(px[u,v][3],)
        im=Image.composite(f,im,M.filter(ImageFilter.GaussianBlur(1.2))); im.save(p)
        S.append(im.crop((50,95,350,395)))
    o=Image.new('RGB',(6*250,-(-len(S)//6)*250),(60,70,85))
    for i,g in enumerate(S): g=g.resize((250,250)); o.paste(g,(i%6*250,i//6*250),g)
    o.save(f'heal-{k}.png')
a,b=[Image.open(f'heal-{k}.png') for k in P]; o=Image.new('RGB',(1500,a.height+b.height)); o.paste(a,(0,0)); o.paste(b,(0,a.height)); o.save('heal.png')
