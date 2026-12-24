from PIL import Image,ImageChops,ImageStat
V='/private/tmp/claude-501/s/787483157581/scratchpad/video/'
for c,lo,hi in (('walk',16,42),('idle',60,118),('wave',18,74)):
    A=[Image.open(V+f'f-{c}/{i:03d}.png').convert('RGB').resize((128,128),Image.BOX) for i in range(1,125)]; M={}
    def D(i,j):
        if (i,j) not in M: M[i,j]=sum(ImageStat.Stat(ImageChops.difference(A[i],A[j])).mean)/3
        return M[i,j]
    mot=sum(D(i,i+2) for i in range(122))/122
    r=sorted(((D(s,s+L)+D(s+2,s+L+2))/2,s,L) for L in range(lo,hi,2) for s in range(2,122-L))
    out=[];
    for x in r:
        if all(abs(x[1]-y[1])>3 or x[2]!=y[2] for y in out): out.append(x)
        if len(out)==6: break
    b=[ImageStat.Stat(a.crop((0,0,12,12))).mean for a in A]; print(c,'step',round(mot,2),[(round(x,2),s,L) for x,s,L in out],'bg',[ (round(min(q)),round(max(q))) for q in zip(*b)])
