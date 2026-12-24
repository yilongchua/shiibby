# puts every approved pose on the dog's own flat backdrop colour
import glob,os
from PIL import Image,ImageChops,ImageFilter
V='/private/tmp/claude-501/s/787483157581/scratchpad/video/'; F='/Users/YLChua/Desktop/shiibby/docs/characters/poses/'
BG={'shiba':(110,165,235),'bernese':(236,120,214),'border-collie':(236,120,214)}
for c,col in BG.items():
    for p in glob.glob(F+c+'/final/*'):
        m=os.path.basename(p).split('.')[0]
        if m in('landed','rising'): continue
        im=Image.open(p).convert('RGB'); r,g,b=im.split(); mx=ImageChops.lighter(r,b)
        a=ImageChops.subtract(g,mx).point(lambda v:max(0,min(255,int(255-(v-12)*255/110)))).filter(ImageFilter.GaussianBlur(.6))
        fg=Image.merge('RGB',(r,ImageChops.darker(g,mx),b)); o=Image.new('RGB',im.size,col); o.paste(fg,(0,0),a); o.save(V+f'in/{c}-{m}.png')
o=Image.new('RGB',(1600,800))
for i,n in enumerate(('bernese-walk','bernese-wave','border-collie-run','border-collie-review','shiba-run','shiba-jump','shiba-dragged','shiba-cute')): o.paste(Image.open(V+f'in/{n}.png').resize((400,400)),(i%4*400,i//4*400))
o.save(V+'bg.png')
