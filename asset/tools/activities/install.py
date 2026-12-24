# install.py pet:scene ... : adds finished activities to asset (existing motions are not touched)
import sys,json,os,shutil,glob
from PIL import Image
def reach(d,can):   # widest drawn extent behind / in front of the middle, over every frame, in points
    b=[(Image.open(f).getchannel('A').point(lambda v:255*(v>25)).getbbox(),Image.open(f).width) for f in sorted(glob.glob(d+'/*.png'))]
    return [round(max((w/2-x[0])/w for x,w in b)*200*can,1),round(max((x[2]-w/2)/w for x,w in b)*200*can,1)]
ART='/Users/YLChua/Desktop/shiibby/asset/'
for a in sys.argv[1:]:
    k,s=a.split(':'); p=ART+k+'/motions.json'; m=json.load(open(p)); os.makedirs('bak',exist_ok=True)
    if not os.path.exists(f'bak/{k}.json'): shutil.copy(p,f'bak/{k}.json')
    meta=json.load(open(f'out/{k}/{s}.json')); src=meta['source'][0]
    shutil.rmtree(ART+f'{k}/{s}',ignore_errors=True); shutil.copytree(f'out/{k}/{s}',ART+f'{k}/{s}'); shutil.copy(f'vids/{src}.mp4',ART+f'{k}/source/')
    meta['reach']=reach(f'out/{k}/{s}',meta.get('canvas',1)); m[s]=meta; json.dump(m,open(p+'.tmp','w'),indent=1); os.replace(p+'.tmp',p); print(k,s,meta['frames'])
