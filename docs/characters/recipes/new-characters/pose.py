# pose.py <seed> <n> key[:pose,pose] ...   needs refs.json (uploaded design files)
import json,sys
from chars import *
R=json.load(open('refs.json')); base,n=int(sys.argv[1]),int(sys.argv[2])
for i in range(n):
    for q in sys.argv[3:]:
        k,_,ps=q.partition(':'); ch,_s=split(k); a,_w,b,limbs,*_=CH[ch]
        for p in (ps.split(',') if ps else POSE[b]):
            print(json.dumps({"name":f"{k}_{p}_{base+i}","body":{"model":"qwen-image-edit-2511-nvfp4","payload":{"prompt":(pose_text(ch,p)+KEEP).format(a=a,limbs=limbs),"negative_prompt":NEG,"seed":base+i,"input_file":R[k],"size":"1024x1024"}}}))
