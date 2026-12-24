# pick.py pet_scene=seed ... : chosen poses, re-keyed onto the exact flat backdrop -> picks/
import sys,os
from PIL import Image
from key import cut
from PIL import ImageChops,ImageFilter,ImageOps
from scene import PINK
os.makedirs('picks',exist_ok=True)
for a in sys.argv[1:]:
    n,s=a.split('='); flip=s.endswith('f'); src=Image.open(f'pose/{n}_{s.rstrip("f")}.jpg').convert('RGB'); im=cut(src,trim=False)
    # floor shadows are a darker pink: treat them as backdrop
    r,g,b=src.split(); k=ImageChops.subtract(ImageChops.darker(r,b),g).point(lambda v:0 if v>58 else 255).filter(ImageFilter.GaussianBlur(.7)); im.putalpha(ImageChops.darker(im.getchannel('A'),k))
    if flip: im=ImageOps.mirror(im)
    o=Image.new('RGBA',im.size,PINK+(255,)); o.alpha_composite(im); o.convert('RGB').save(f'picks/{n}.png')
