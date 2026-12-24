import os,sys,json
from PIL import Image,ImageDraw,ImageFilter,ImageChops
def blobs(im,k):
    L=im.convert('RGB').convert('L'); med=L.filter(ImageFilter.MedianFilter(27)); t=28 if k=='capybara' else 38
    m=ImageChops.subtract(med,L).point(lambda v:255*(v>t)); ins=im.getchannel('A').point(lambda v:255*(v>250)).filter(ImageFilter.MinFilter(11))
    m=ImageChops.multiply(m,ins); w,h=m.size; px=m.load(); r=[]
    for y in range(h):
        for x in range(w):
            if px[x,y]:
                st=[(x,y)]; px[x,y]=0; n=0; b=[x,y,x,y]
                while st:
                    u,v=st.pop(); n+=1; b=[min(b[0],u),min(b[1],v),max(b[2],u),max(b[3],v)]
                    for du in(-1,0,1):
                        for dv in(-1,0,1):
                            p,q=u+du,v+dv
                            if 0<=p<w and 0<=q<h and px[p,q]: px[p,q]=0; st.append((p,q))
                if 6<n<450 and max(b[2]-b[0],b[3]-b[1])<30: r.append((b[0],b[1],b[2]+1,b[3]+1))
    return r
if __name__=='__main__':
    out={}
    for k in ('shibby','capybara'):
        d=f'r9131/{k}/tail'; f=sorted(os.listdir(d)); C=8; S=230; o=Image.new('RGB',(C*S,-(-len(f)//C)*S),(150,160,170)); D=ImageDraw.Draw(o)
        for i,p in enumerate(f):
            im=Image.open(f'{d}/{p}').convert('RGBA'); b=blobs(im,k); out[f'{k}/{p}']=b
            c=(50,95,350,395); g=im.crop(c).resize((S,S),Image.LANCZOS); x,y=i%C*S,i//C*S; o.paste(g,(x,y),g); D.text((x+2,y+2),p[:2],fill='black')
            for n,q in enumerate(b):
                z=S/300; X=[x+(q[0]-50)*z-2,y+(q[1]-95)*z-2,x+(q[2]-50)*z+2,y+(q[3]-95)*z+2]; D.rectangle(X,outline=(0,0,255)); D.text((X[2]+1,X[1]-4),str(n),fill=(0,0,255))
        o.save(f'dots-{k}.png')
    json.dump(out,open('dots.json','w'))
