# mkpose.py <seed> <n> pet:scene,scene ...
import json,sys
from acts import *
R=json.load(open('refs.json')); b,n=int(sys.argv[1]),int(sys.argv[2])
for q in sys.argv[3:]:
    k,ss=q.split(':')
    for s in ss.split(','):
        for i in range(n): print(json.dumps({"name":f"{k}_{s}_{b+i}","body":{"model":"qwen-image-edit-2511-nvfp4","payload":{"prompt":pose(k,s),"negative_prompt":NEG,"seed":b+i,"input_file":R[f'{k}_{s}'],"size":"1024x1024"}}}))
