# make.py <out root> pet:scene=clipname[,opt=value...] ... : clips -> frames + motions.json entries, printed quality numbers, check sheet
import sys,os,json,shutil,subprocess
from concurrent.futures import ProcessPoolExecutor
from PIL import Image,ImageChops,ImageStat,ImageDraw
from key import cut,solid
from scene import LAY
ART='/Users/YLChua/Desktop/shiibby/asset/'
# loop length range (source frames at 24 fps), source step
KIND={'eat':(16,60,2),'drink':(16,72,2),'sleep':(60,118,2),'swing':(28,100,1),'tail':(12,72,2)}
HOP=25   # swing: feet this many points above the ground
def D(a,b): return sum(ImageStat.Stat(ImageChops.difference(a,b)).mean)/3
def frames(c):
    if not os.path.exists(f'fx/{c}/120.png'):
        os.makedirs(f'fx/{c}',exist_ok=True); subprocess.run(['ffmpeg','-v','error','-y','-i',f'vids/{c}.mp4',f'fx/{c}/%03d.png'],check=True)
    return len(os.listdir(f'fx/{c}'))
def small(c,n): return [Image.open(f'fx/{c}/{i:03d}.png').convert('RGB').resize((96,96),Image.BOX) for i in range(1,n+1)]
def loop(A,lo,hi):
    best=[]
    for L in range(lo,hi+1,2):
        for s in range(2,len(A)-L-1): best.append(((D(A[s],A[s+L])+D(A[s+1],A[s+L+1]))/2+.006*L,s,L))
    return min(best)
def job(t):
    root,k,s,c,opt=t; n=frames(c); A=small(c,n); drift=round(D(A[0],A[-1]),2)
    idle=json.load(open(ART+k+'/motions.json'))['idle']['bounds']; H=(idle[3][0]-idle[1][0])/2      # pet height in points
    d=Image.open(f'design/{k}.png'); q=.75                                                             # 1024 picture -> 768 clip
    if s=='hill':
        h=json.load(open('hill.json'))[k]; S=H/(h['h']*q); cx,gy=h['cx0']*q,h['y0']*q; stop=next(i for i in range(n-1,0,-1) if D(A[i],A[n-1])>1.2); go=next(i for i in range(n) if D(A[i],A[0])>.6)
        fr=list(range(int(opt.get('from',max(0,go-4))),min(n,int(opt.get('to',stop+16))),2)); fps=12; rep=False; info=''
        ex=[round((h['cx1']-h['cx0'])*q*S,1),round((h['y0']-h['y1'])*q*S,1)]
    else:
        f,lx,ly=LAY[s]; z=min(f*1024/d.height,(f*1.25)*1024/d.width); S=H/(d.height*z*q)*float(opt.get('size',1)); cx,gy=lx*q,ly*q
        lo,hi,st=KIND[s]
        if 'start' in opt: st0,L=int(opt['start']),int(opt['len']); cost=0
        else: cost,st0,L=loop(A,int(opt.get('lo',lo)),int(opt.get('hi',hi)))
        fr=list(range(st0,st0+L,st)); fps=24//st; rep=True; ex=None; info=f'loop cost {cost:.2f} start {st0} len {L}'
    def one(i):
        g=cut(Image.open(f'fx/{c}/{i+1:03d}.png'))
        if s=='tail':   # fast feet blur into the backdrop: take the pink out of their edges
            r,gg,b,al=g.split(); ex=ImageChops.subtract(ImageChops.darker(r,b),gg.point(lambda v:min(255,v+5))); g=Image.merge('RGBA',(ImageChops.subtract(r,ex),gg,ImageChops.subtract(b,ex),al))
        return g
    cuts=[one(i) for i in fr]; bb=[solid(x) for x in cuts]
    l,t0,r,b=min(x[0] for x in bb),min(x[1] for x in bb),max(x[2] for x in bb),max(x[3] for x in bb)
    if s=='swing': gy=b+HOP/S; cx=(l+r)/2; ex=[0,HOP]
    elif s!='hill': gy=b if 'gy' not in opt else float(opt['gy'])
    if s in('sleep','tail'): cx=(l+r)/2
    m=6; can=max(1,(max(cx-l,r-cx)*S+m)/100,((gy-t0)*S+m)/176); can=round(can+.004,2) if can>1 else 1; px=min(600,2*round(200*can))
    P=px/(200*can)                                                                                    # pixels per point
    o=f'{root}/{k}/{s}'; shutil.rmtree(o,ignore_errors=True); os.makedirs(o); w=round(768*S*P)
    for i,x in enumerate(cuts):
        g=Image.new('RGBa',(px,px)); g.paste(x.convert('RGBa').resize((w,w),Image.LANCZOS),(round(px/2-cx*S*P),round(px-24*can*P-gy*S*P))); g.convert('RGBA').save(f'{o}/{i+1:02d}.png')
    meta={'frames':len(fr),'fps':fps,'seconds':round(len(fr)/fps,2),'repeats':rep,'loop_frames':[1,len(fr)] if rep else None,'canvas':can,'source':[c,fr[0],fr[-1],fr[1]-fr[0]]}
    if ex: meta['exit']=ex
    json.dump(meta,open(f'{root}/{k}/{s}.json','w'))
    e='' if l>4 and t0>4 and r<764 and b<764 else ' TOUCHES EDGE'
    return f'{k:14}{s:6}{len(fr):3} fr canvas {can} px {px} box {(l,t0,r,b)} {info} drift {drift} exit {ex}{e}'
def sheet(root,k,scenes,out,cols=10,s=150):
    o=Image.new('RGB',(cols*s,len(scenes)*s),(210,215,222)); d=ImageDraw.Draw(o)
    for y,a in enumerate(scenes):
        fs=sorted(os.listdir(f'{root}/{k}/{a}'));
        for x in range(cols):
            g=Image.open(f'{root}/{k}/{a}/{fs[x*len(fs)//cols]}').resize((s,s),Image.LANCZOS); o.paste(g,(x*s,y*s),g)
        d.text((4,y*s+4),f'{k} {a}',fill='black')
    o.save(out)
if __name__=='__main__':
    root=sys.argv[1]; T=[]
    for a in sys.argv[2:]:
        h,_,v=a.partition('='); k,s=h.split(':'); c,*op=v.split(','); T.append((root,k,s,c,dict(x.split('=') for x in op)))
    with ProcessPoolExecutor(6) as e: print('\n'.join(e.map(job,T)))
    for k in dict.fromkeys(t[1] for t in T): sheet(root,k,[t[2] for t in T if t[1]==k],f'sheet-{k}.png')
