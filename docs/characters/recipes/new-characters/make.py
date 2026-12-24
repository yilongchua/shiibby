# make.py <key> <pet id> : reads <key>.pick.json, writes artwork-h3/<pet id>/ frames, motions.json, sheet, preview
import sys,os,json,shutil,subprocess
from PIL import Image,ImageChops,ImageStat,ImageDraw,ImageFont
from concurrent.futures import ProcessPoolExecutor
from chars import CH,split
V='./work/'; dog=sys.argv[1]; O=f'./artwork-h3/{sys.argv[2]}/'; X=V+'fx/'; H=CH[split(dog)[0]][5]
P=json.load(open(V+dog+'.pick.json')); BLUE=CH[split(dog)[0]][4]=='blue'
def cut(p):
    im=Image.open(p).convert('RGB'); bg=tuple(round(x) for x in ImageStat.Stat(im.crop((0,0,40,40))).mean); r,g,b=im.split()
    k=ImageChops.subtract(b,r) if BLUE else ImageChops.subtract(ImageChops.darker(r,b),g); full=(bg[2]-bg[0]) if BLUE else min(bg[0],bg[2])-bg[1]; lo=22 if BLUE else 30
    a=k.point(lambda v:max(0,min(255,round(255-(v-lo)*255/(full-lo-14))))); inv=ImageChops.invert(a)
    pm=[ImageChops.darker(ImageChops.subtract(c,inv.point(lambda v,q=q:round(v*q/255))),a) for c,q in zip((r,g,b),bg)]
    q=Image.merge('RGBa',(*pm,a)).convert('RGBA'); r,g,b,a=q.split()
    if BLUE: b=ImageChops.darker(b,ImageChops.lighter(r,g))
    else:
        lim=g.point(lambda v:min(255,v+26)); m=ImageChops.darker(r,b); ex=ImageChops.subtract(m,lim); r=ImageChops.subtract(r,ex); b=ImageChops.subtract(b,ex)
    a=a.point(lambda v:max(0,min(255,round((v-70)*255/185))))   # trims the light rim
    return Image.merge('RGBA',(r,g,b,a))
def solid(i): return i.getchannel('A').point(lambda v:255 if v>128 else 0).getbbox()
def one(t):
    m,k,clip,n,S,cx,gy=t; 
    if clip.endswith('s'): S,cx,gy=S/.8,384+(cx-384)*.8,384+(gy-384)*.8   # clip made from 80 % size pictures
    w=round(768*S); x=cut(X+f'{clip}/{n+1:03d}.png').convert('RGBa').resize((w,w),Image.LANCZOS); o=Image.new('RGBa',(400,400)); o.paste(x,(round(200-cx*S),round(352-gy*S))); o=o.convert('RGBA'); d=solid(o)[3]-353; o=ImageChops.offset(o,0,-d) if d>0 else o   # never below the ground line
    o.save(O+f'{m}/{k:02d}.png'); return m,solid(o)
def small(clip): return [Image.open(X+f'{clip}/{i:03d}.png').convert('RGB').resize((96,96),Image.BOX) for i in range(1,125)]
def D(a,b): return sum(ImageStat.Stat(ImageChops.difference(a,b)).mean)/3
def analyse(clip):
    A=small(clip); return clip,A
def loop(A,lo,hi,s0=None):
    c=[]
    for L in range(lo,hi+1,2):
        for s in ([s0] if s0 is not None else range(2,121-L)):
            if s+L+1<124: c.append(((D(A[s],A[s+L])+D(A[s+1],A[s+L+1]))/2+(0.01*L),s,L))
    return min(c)
def moving(A,thr=2.2):
    keep=[0]
    for i in range(1,124):
        if i>=keep[-1]+2 and D(A[keep[-1]],A[i])>=thr: keep.append(i)
    return keep
def pickn(l,n): return [l[round(i*(len(l)-1)/(n-1))] for i in range(n)]
# movements played once, at 24 fps: frames for going down, middle (source step or count), coming back
FAST={'jump':24,'cute':(14,20),'wave':(10,2),'review':(12,2),'expectant':(10,1)}
def fast(m,f,c,lp):
    if m=='jump': return pickn(f,24),None
    if m=='cute':
        u=[f[0]]
        for x in f[1:]:
            if x[1]>u[-1][1]: u.append(x)
            else: break
        a,h=FAST[m]; top=u[-h//2:]; up=pickn(u[:-h//2]+[top[0]],a); return up+pickn(top+top[::-1],h)+up[::-1],None
    a,st=FAST[m]; up=pickn(f[:lp[0]-1],a); mid=f[lp[0]-1:lp[1]]; q=mid[0][1]; e=mid[-1][1]+(mid[1][1]-mid[0][1]); mid=[(c[1],x) for x in range(q,e,st)]
    return up+mid+up[::-1],[a+1,a+len(mid)]
if __name__=='__main__':
    clips=sorted({c for v in P.values() for c in (v['clips'] if isinstance(v['clips'],list) else [v['clips']])}|{P['idle']['clips'][0]})
    ps=[]
    for c in clips:
        if not os.path.exists(X+c+'/124.png'): os.makedirs(X+c,exist_ok=True); ps.append(subprocess.Popen(['ffmpeg','-v','error','-y','-i',V+'vids/'+c+'.mp4',X+c+'/%03d.png']))
    [p.wait() for p in ps]
    with ProcessPoolExecutor(8) as e: A=dict(e.map(analyse,clips))
    bb=solid(cut(X+P['idle']['clips'][0]+'/001.png')); S=H/(bb[3]-bb[1]); cx=(bb[0]+bb[2])/2; gy=bb[3]
    if (bb[2]-bb[0])*S>300: S=300/(bb[2]-bb[0])
    os.makedirs(O+'source',exist_ok=True); [shutil.copy(V+'vids/'+c+'.mp4',O+'source/') for c in clips]
    seq={}; meta={}
    for m,v in P.items():
        c=v['clips']; f=[]; lp=None
        if 'frames' in v: f=[(x[0],x[1]) for x in v['frames']]; lp=v.get('loop')
        elif v['kind']=='loop':
            q,s,L=loop(A[c[0]],*v['len'],v.get('start')); n=v.get('n') or L//2; f=[(c[0],s+round(k*L/n)) for k in range(n)]; lp=[1,n]; print(m,'loop cost',round(q,2),'start',s,'len',L)
        elif v['kind']=='there-and-back':
            u=moving(A[c[0]],v.get('thr',2.2)); h=v.get('hold',4); hold=list(range(u[-1]+2,min(124,u[-1]+2+2*h),2)); f=[(c[0],x) for x in u+hold+u[::-1]]
        else:
            u=moving(A[c[0]]); st=v.get('step',3); q,s,L=loop(A[c[1]],*v['len'],2); mid=[(c[1],x) for x in range(s,s+L,st)]; f=[(c[0],x) for x in u]+mid+[(c[0],x) for x in u[::-1]]; lp=[len(u)+1,len(u)+len(mid)]; print(m,'middle loop cost',round(q,2),'len',L)
        fps=12
        if m in FAST: old=len(f)/12; f,lp=fast(m,f,c,lp); fps=24; print(f'{m}: {old:.1f} s -> {len(f)/24:.1f} s, x{old/(len(f)/24):.1f}')
        if 'swing' in v:   # wave from one clean stretch of the clip: first, last, start, times
            q,e,st,n=v['swing']; one_=list(range(st,e+1))+list(range(q,st)); up=f[:10]; mid=[(c[1],x) for _ in range(n) for x in one_]; f=up+mid+up[::-1]; lp=[11,10+len(mid)]; print(f'wave from frames {q}-{e}: {len(f)/24:.1f} s')
        seq[m]=f; meta[m]={'frames':len(f),'fps':fps,'seconds':round(len(f)/fps,2),'repeats':v['kind']=='loop','loop_frames':lp,'source':[list(x) for x in f]}
    for m in seq: shutil.rmtree(O+m,ignore_errors=True); os.makedirs(O+m)
    with ProcessPoolExecutor(8) as e: R=list(e.map(one,[(m,k+1,c,n,S,cx,gy) for m,f in seq.items() for k,(c,n) in enumerate(f)],chunksize=4))
    for m in seq:
        b=[x[1] for x in R if x[0]==m]; r=[(min(q),max(q)) for q in zip(*b)]; meta[m]['bounds']=r; bad=r[0][0]<8 or r[2][1]>392 or r[1][0]<8 or r[3][1]>392; print(f'{m:10}{len(b):3} frames  left {r[0]} top {r[1]} right {r[2]} bottom {r[3]}',' TOO CLOSE TO EDGE' if bad else '')
    json.dump(meta,open(O+'motions.json','w'),indent=1)
    L={m:[Image.open(O+f'{m}/{k:02d}.png').copy() for k in range(1,len(seq[m])+1)] for m in seq}
    ft=ImageFont.truetype("/System/Library/Fonts/Helvetica.ttc",18); s=110; W=17; rows=sum(-(-len(f)//W) for f in L.values()); o=Image.new('RGB',(90+W*s,rows*s),(30,32,38)); d=ImageDraw.Draw(o); y=0
    for m,f in L.items():
        d.text((4,y+40),m,font=ft,fill='white')
        for k,g in enumerate(f): t=g.crop((60,115,340,395)).resize((s,s)); o.paste(t,(90+k%W*s,y+k//W*s),t)
        y+=-(-len(f)//W)*s
    o.save(V+dog+'-all.png')
    pv=V+'pv-'+dog; shutil.rmtree(pv,ignore_errors=True); os.makedirs(pv); order=['idle','walk','run','cute','wave','jump','review','expectant','dragged','falling']; order=[m for m in order if m in L]
    for t in range(240):
        o=Image.new('RGB',(5*300,600),(245,245,247)); d=ImageDraw.Draw(o); d.rectangle((0,300,1500,600),fill=(30,32,38))
        for i,m in enumerate(order):
            g=L[m][(t*meta[m]['fps']//24)%len(L[m])].crop((40,95,360,395)).resize((300,281)); x,y=i%5*300,i//5*300; o.paste(g,(x,y+12),g); d.text((x+8,y+6),m,font=ft,fill='#333' if y==0 else '#ddd')
        o.save(f'{pv}/{t:03d}.png')
    subprocess.run(['ffmpeg','-v','error','-y','-framerate','24','-i',pv+'/%03d.png','-c:v','libx264','-pix_fmt','yuv420p','-crf','17','-r','24',O+'preview.mp4'])
