# upload.sh <refs.json> file.png ...  (key = file name) merges into refs
R=$1; shift; T=$(mktemp -d); for f in "$@"; do cp "$f" $T/; done
tar -C $T -cf - . | ssh -o BatchMode=yes ylchua-server 'd=$(mktemp -d); tar -C $d -xf -; for f in $d/*.png; do echo "$(basename $f .png) $(curl -s -m 20 -F "file=@$f;type=image/png" http://127.0.0.1:9000/api/uploads)"; done; rm -rf "$d"' | python3 -I -c '
import sys,json,os
p=sys.argv[1]; R=json.load(open(p)) if os.path.exists(p) else {}
for l in sys.stdin: k,v=l.split(" ",1); R[k]=json.loads(v)["input_file"]
json.dump(R,open(p,"w"),indent=0); print(len(R),"refs")' $R; rm -rf $T
