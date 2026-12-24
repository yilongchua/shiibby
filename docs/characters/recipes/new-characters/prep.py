# prep.py key ... : design + chosen poses onto the clip backdrop -> in/<key>_<pose>.png ; poses/<key>/<pose>.jpg are the chosen ones
import sys,os
from PIL import Image,ImageChops,ImageFilter,ImageDraw
from chars import *
for k in sys.argv[1:]:
    col=BLUE if CH[split(k)[0]][4]=='blue' else PINK
    for f in sorted(os.listdir('poses/'+k)):
        im=Image.open(f'poses/{k}/{f}').convert('RGB'); r,g,b=im.split(); mx=ImageChops.lighter(r,b)
        a=ImageChops.subtract(g,mx).point(lambda v:max(0,min(255,int(255-(v-12)*255/110)))).filter(ImageFilter.GaussianBlur(.6))
        # keep only the character: drops loose motion lines
        m=a.point(lambda v:255 if v>90 else 0); bb=m.getbbox(); c=((bb[0]+bb[2])//2,(bb[1]+bb[3])//2); assert m.getpixel(c)==255,(k,f)
        ImageDraw.floodfill(m,c,128); m=m.point(lambda v:255 if v==128 else 0).filter(ImageFilter.MaxFilter(7)); a=ImageChops.darker(a,m)
        o=Image.new('RGB',im.size,col); o.paste(Image.merge('RGB',(r,ImageChops.darker(g,mx),b)),(0,0),a); o.save(f'in/{k}_{f.split(".")[0]}.png')
