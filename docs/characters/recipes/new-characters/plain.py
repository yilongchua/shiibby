# plain.py <pet id> : removes the small pink tummy swirl from finished frames (pink marks fully enclosed by the cream tummy)
import os,sys,shutil
from collections import deque
from PIL import Image,ImageFilter
R='./artwork-h3/'+sys.argv[1]+'/'; K='plain-orig/'+sys.argv[1]+'/'
def holes(im):
    W,H=im.size; p=im.load()
    cream=[[p[x,y][3]>200 and p[x,y][0]>215 and p[x,y][1]>188 and p[x,y][2]>150 and p[x,y][0]-p[x,y][1]<48 for x in range(W)] for y in range(H)]
    seen=[[False]*W for _ in range(H)]; best=None
    for y in range(H):
        for x in range(W):
            if cream[y][x] and not seen[y][x]:
                q=deque([(x,y)]); seen[y][x]=True; c=[]
                while q:
                    a,b=q.popleft(); c.append((a,b))
                    for i,j in ((a+1,b),(a-1,b),(a,b+1),(a,b-1)):
                        if 0<=i<W and 0<=j<H and cream[j][i] and not seen[j][i]: seen[j][i]=True; q.append((i,j))
                cy=sum(b for _,b in c)/len(c)
                if cy>200 and (best is None or len(c)>len(best)): best=c
    if not best: return [],None
    S=set(best); xs=[a for a,_ in best]; ys=[b for _,b in best]; x0,x1,y0,y1=min(xs)-1,max(xs)+1,min(ys)-1,max(ys)+1
    out={(x0,y0)}; q=deque(out)
    while q:
        a,b=q.popleft()
        for i,j in ((a+1,b),(a-1,b),(a,b+1),(a,b-1)):
            if x0<=i<=x1 and y0<=j<=y1 and (i,j) not in S and (i,j) not in out: out.add((i,j)); q.append((i,j))
    return [(i,j) for i in range(x0,x1+1) for j in range(y0,y1+1) if (i,j) not in S and (i,j) not in out],S
from concurrent.futures import ProcessPoolExecutor
def one(f):
    im=Image.open(K+f).convert('RGBA'); h,S=holes(im)
    if not h: return f,0
    M=set()
    for a,b in h:
        for i in range(-2,3):
            for j in range(-2,3):
                if (a+i,b+j) in S or (a+i,b+j) in h_set(h): M.add((a+i,b+j))
    p=im.load(); todo=set(M)
    # fill inwards from the clean cream around the mark
    while todo:
        ring={}
        for a,b in todo:
            n=[p[i,j] for i in range(a-2,a+3) for j in range(b-2,b+3) if (i,j) not in todo and (i,j) in S or (i,j) in M and (i,j) not in todo]
            if n: ring[(a,b)]=tuple(round(sum(c[k] for c in n)/len(n)) for k in range(4))
        if not ring: break
        for k,v in ring.items(): p[k]=v
        todo-=set(ring)
    im.save(R+f); return f,len(h)
_c={}
def h_set(h):
    k=id(h)
    if k not in _c: _c.clear(); _c[k]=set(h)
    return _c[k]
if __name__=='__main__':
    F=[f'{m}/{f}' for m in sorted(os.listdir(R)) if os.path.isdir(R+m) and m!='source' for f in sorted(os.listdir(R+m)) if f.endswith('.png')]
    if not os.path.exists(K):
        for f in F: os.makedirs(os.path.dirname(K+f),exist_ok=True); shutil.copy(R+f,K+f)
    with ProcessPoolExecutor(8) as e: r=list(e.map(one,F,chunksize=4))
    mm={}
    for f,n in r: mm.setdefault(f.split('/')[0],[]).append(n)
    for m,v in mm.items(): print(m,len(v),'frames; mark size min',min(v),'max',max(v))
