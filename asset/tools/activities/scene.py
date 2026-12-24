# scene.py : cut each design from green and place it on the pink backdrop, at a known scale and ground line
import json,sys
from PIL import Image,ImageChops,ImageFilter,ImageDraw
PINK=(236,120,214)
IDS=['shibby','bernese','border-collie','carrot','bunny','capybara','penguin-3','seal']
# layout: pet height as a share of the 1024 picture, centre x, ground y
LAY={'eat':(.50,400,860),'drink':(.50,400,860),'sleep':(.50,512,820),'swing':(.40,512,880),'tail':(.52,512,820)}
def design(k):
    im=Image.open(f'src/{k}.jpg').convert('RGB'); r,g,b=im.split(); mx=ImageChops.lighter(r,b)
    a=ImageChops.subtract(g,mx).point(lambda v:max(0,min(255,int(255-(v-12)*255/110)))).filter(ImageFilter.GaussianBlur(.6))
    m=a.point(lambda v:255 if v>90 else 0); bb=m.getbbox(); c=((bb[0]+bb[2])//2,(bb[1]+bb[3])//2); assert m.getpixel(c)==255,k
    ImageDraw.floodfill(m,c,128); m=m.point(lambda v:255 if v==128 else 0); bb=m.getbbox(); a=ImageChops.darker(a,m.filter(ImageFilter.MaxFilter(7)))
    q=Image.merge('RGBA',(r,ImageChops.darker(g,mx),b,a)); return q.crop(bb)
if __name__=='__main__':
    for k in IDS:
        d=design(k); d.save(f'design/{k}.png'); w,h=d.size
        for s,(f,cx,gy) in LAY.items():
            z=min(f*1024/h,(f*1.25)*1024/w); e=d.resize((round(w*z),round(h*z)),Image.LANCZOS)
            o=Image.new('RGB',(1024,1024),PINK); o.paste(e,(round(cx-e.width/2),gy-e.height),e); o.save(f'in/{k}_{s}.png')
