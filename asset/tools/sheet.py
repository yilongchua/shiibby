import sys,subprocess
from PIL import Image,ImageDraw,ImageFont
out,*ns=sys.argv[1:]; f=ImageFont.truetype("/System/Library/Fonts/Helvetica.ttc",20); ims=[]
ps=[subprocess.Popen(['ffmpeg','-v','error','-y','-i',n+'.mp4','-vf',"select='not(mod(n\\,11))',scale=260:-1,tile=6x2",'-frames:v','1','s-'+n+'.png']) for n in ns]; [p.wait() for p in ps]
ims=[(n,Image.open('s-'+n+'.png')) for n in ns]; o=Image.new('RGB',(ims[0][1].width,sum(i.height+28 for _,i in ims)),'white'); d=ImageDraw.Draw(o); y=0
for n,i in ims: d.text((6,y+3),n,font=f,fill='#111'); o.paste(i,(0,y+28)); y+=i.height+28
o.save(out)
