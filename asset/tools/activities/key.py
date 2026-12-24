# pink key -> premultiplied-safe RGBA, for pictures (1024) and clip frames (768)
from PIL import Image,ImageChops,ImageStat
def cut(im,trim=True):
    im=im.convert('RGB'); bg=tuple(round(x) for x in ImageStat.Stat(im.crop((0,0,40,40))).median); r,g,b=im.split()
    k=ImageChops.subtract(ImageChops.darker(r,b),g); full=min(bg[0],bg[2])-bg[1]; lo=30
    a=k.point(lambda v:max(0,min(255,round(255-(v-lo)*255/(full-lo-14))))); inv=ImageChops.invert(a)
    pm=[ImageChops.darker(ImageChops.subtract(c,inv.point(lambda v,q=q:round(v*q/255))),a) for c,q in zip((r,g,b),bg)]
    q=Image.merge('RGBa',(*pm,a)).convert('RGBA'); r,g,b,a=q.split()
    lim=g.point(lambda v:min(255,v+26)); m=ImageChops.darker(r,b); ex=ImageChops.subtract(m,lim); r=ImageChops.subtract(r,ex); b=ImageChops.subtract(b,ex)
    if trim: a=a.point(lambda v:max(0,min(255,round((v-70)*255/185))))
    return Image.merge('RGBA',(r,g,b,a))
def solid(i): return i.getchannel('A').point(lambda v:255 if v>128 else 0).getbbox()
