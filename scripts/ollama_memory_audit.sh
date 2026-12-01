#!/bin/bash
set -u
HOST="\${OLLAMA_HOST:-http://127.0.0.1:11435}"
echo "=== Ollama memory audit (read-only) ==="
date
echo "OLLAMA_HOST=$HOST"
if command -v ollama >/dev/null 2>&1; then
  ollama --version 2>&1 || true
  echo "--- ollama ps ---"
  OLLAMA_HOST="$HOST" ollama ps 2>&1 || true
else
  echo "ollama CLI: not found in PATH"
fi
echo "--- API /api/ps ---"
python3 - "$HOST" <<'PY'
import json,sys,urllib.request
url=sys.argv[1].rstrip("/")+"/api/ps"
try:
    req=urllib.request.Request(url,headers={"Accept":"application/json"})
    with urllib.request.urlopen(req,timeout=4) as r:
        data=json.load(r)
    models=data.get("models",[])
    print("api_reachable=true")
    print("loaded_model_count=%d"%len(models))
    for m in models:
        print("MODEL name=%s size_bytes=%s size_vram_bytes=%s expires_at=%s"%(m.get("name"),m.get("size"),m.get("size_vram"),m.get("expires_at")))
except Exception as e:
    print("api_reachable=false error=%s"%type(e).__name__+":"+str(e))
PY
echo "--- Ollama-related processes (RSS is resident MB) ---"
ps -axo pid=,ppid=,rss=,%mem=,etime=,command= | awk 'BEGIN{IGNORECASE=1} /ollama|ollama runner/ {printf "pid=%s ppid=%s rss_mb=%.1f mem_pct=%s elapsed=%s cmd=",$1,$2,$3/1024,$4,$5; for(i=6;i<=NF;i++) printf "%s%s",(i==6?"":" "),$i; print ""}' | head -n 30
echo "--- Ollama launch services ---"
launchctl list 2>/dev/null | grep -i ollama || true
echo "--- Listener on configured port ---"
lsof -nP -iTCP:11435 -sTCP:LISTEN 2>/dev/null || true
echo "=== End read-only audit ==="
