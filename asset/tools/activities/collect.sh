cd /private/tmp/claude-501/s/060833776648/scratchpad/act; mkdir -p $2
for k in $(seq 1 1500); do
 left=0
 while read -r n id <&3; do
  { [ -s "$2/$n.$3" ] || [ -e "$2/$n.failed" ]; } && continue
  j=$(ssh -n -o BatchMode=yes -o ConnectTimeout=8 ylchua-server "curl -s -m 8 http://127.0.0.1:9000/api/jobs/$id")
  s=$(printf '%s' "$j" | python3 -I -c 'import json,sys
try:
  d=json.load(sys.stdin); print(d["status"], ((d.get("result") or {}).get("urls") or [""])[0])
except Exception: print("unknown")')
  case "$s" in
   succeeded*) ssh -n -o BatchMode=yes ylchua-server "curl -s -m 30 'http://127.0.0.1:9000${s#succeeded }'" > "$2/$n.part" && mv "$2/$n.part" "$2/$n.$3";;
   failed*|cancelled*) echo "$j" | head -c 600 > "$2/$n.failed"; echo "$n failed";;
   *) left=1; break;;
  esac
 done 3< "$1"
 [ $left = 0 ] && { echo ALL DONE; exit 0; }
 sleep 6
done; echo TIMED OUT
