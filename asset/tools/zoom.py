import sys
from PIL import Image,ImageDraw
dog,out=sys.argv[1:3]; it=[x.split(':') for x in sys.argv[3:]]; W=5; s=380; o=Image.new('RGB',(W*s,-(-len(it)//W)*s),(30,32,38)); d=ImageDraw.Draw(o)
root='/Users/YLChua/Desktop/shiibby/asset'; app_id={'shiba':'shibby','rabbit-plush-2':'carrot','rabbit-simple-2':'bunny'}.get(dog,dog)
for i,(m,k) in enumerate(it):
    g=Image.open(f'{root}/{app_id}/{m}/{int(k):02d}.png').crop((80,130,320,370)).resize((s,s),Image.LANCZOS); x,y=i%W*s,i//W*s
    if i//W%2: d.rectangle((x,y,x+s,y+s),fill=(245,245,247))
    o.paste(g,(x,y),g); d.text((x+6,y+6),m+' '+k,fill='red')
o.save(out)
