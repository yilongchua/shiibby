ssh -o BatchMode=yes -o ConnectTimeout=8 ylchua-server 'python3 -I -c "
import sys,json,urllib.request as u
for l in sys.stdin:
    j=json.loads(l)
    r=u.Request(\"http://127.0.0.1:9000/api/jobs\",json.dumps(j[\"body\"]).encode(),{\"Content-Type\":\"application/json\"})
    print(j[\"name\"],json.load(u.urlopen(r,timeout=15))[\"id\"])
"' < "$1"
