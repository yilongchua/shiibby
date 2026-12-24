import sys,glob
from PIL import Image,ImageDraw
out,cols,size,*f=sys.argv[1:]; cols,size=int(cols),int(size); f=[x for x in f]
o=Image.new('RGB',(cols*size,-(-len(f)//cols)*size)); d=ImageDraw.Draw(o)
for i,p in enumerate(f):
    o.paste(Image.open(p).convert('RGB').resize((size,size)),(i%cols*size,i//cols*size)); d.text((i%cols*size+6,i//cols*size+6),p.split('/')[-1],fill='black')
o.save(out)
