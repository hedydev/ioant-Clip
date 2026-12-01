#!/bin/bash
set -u
echo "=== Ollama memory/service audit (read-only) ==="
date
echo "--- Ollama CLI ---"
if command -v ollama >/dev/null 2>&1; then ollama --version 2>&1 || true; else echo "ollama CLI: not found"; fi
echo "--- API and loaded models on both known ports ---"
for PORT in 11435 11434; do
  HOST="http://127.0.0.1:$PORT"
  echo "PORT $PORT"
  OLLAMA_HOST="$HOST" ollama ps 2>&1 || true
  python3 - "$HOST" <<'PY'
import json,sys,urllib.request
host=sys.argv[1]
try:
    req=urllib.request.Request(host+"/api/ps",headers={"Accept":"application/json"})
    with urllib.request.urlopen(req,timeout=3) as response:
        payload=json.load(response)
    models=payload.get("models",[])
    print("api_reachable=true loaded_model_count=%d"%len(models))
    for model in models:
        print("MODEL name=%s size_bytes=%s size_vram_bytes=%s expires_at=%s"%(model.get("name"),model.get("size"),model.get("size_vram"),model.get("expires_at")))
except Exception as error:
    print("api_reachable=false error=%s:%s"%(type(error).__name__,error))
PY
  lsof -nP -iTCP:"$PORT" -sTCP:LISTEN 2>/dev/null || true
done
echo "--- Ollama-related processes (RSS is resident MB) ---"
ps -axo pid=,ppid=,rss=,%mem=,etime=,command= | awk 'BEGIN{IGNORECASE=1} /ollama|ollama runner/ {printf "pid=%s ppid=%s rss_mb=%.1f mem_pct=%s elapsed=%s cmd=",$1,$2,$3/1024,$4,$5; for(i=6;i<=NF;i++) printf "%s%s",(i==6?"":" "),$i; print ""}' | head -n 30
echo "--- Ollama server process ownership ---"
OLLAMA_PIDS="$(pgrep -f '^/opt/homebrew/bin/ollama serve
UID_NOW="$(id -u)"
launchctl list 2>/dev/null | grep -i ollama || true
launchctl print "gui/$UID_NOW/com.ioant.openclaw.ollama" 2>/dev/null | grep -E 'state =|path =|program =|arguments =|pid =|last exit code|KeepAlive|RunAtLoad|throttle|runs =|last exit' | head -n 50 || true
echo "--- LaunchAgent plist metadata ---"
python3 - "$HOME/Library/LaunchAgents" <<'PY'
import pathlib,plistlib,sys
root=pathlib.Path(sys.argv[1])
for path in root.glob("*ollama*.plist"):
    try:
        data=plistlib.loads(path.read_bytes())
        print("PLIST",path.name,"Label=",data.get("Label"),"Program=",data.get("Program"),"ProgramArguments=",data.get("ProgramArguments"),"KeepAlive=",data.get("KeepAlive"),"RunAtLoad=",data.get("RunAtLoad"),"ThrottleInterval=",data.get("ThrottleInterval"))
        env=data.get("EnvironmentVariables",{})
        if env: print("EnvironmentVariableNames=",sorted(env.keys()))
    except Exception as error:
        print("PLIST_ERROR",path.name,type(error).__name__)
PY
echo "--- service wrapper (sensitive assignments redacted) ---"
python3 - "$HOME/Library/Application Support/ioant-openclaw-ops/ollama/ollama-service.sh" <<'PY'
import pathlib,re,sys
p=pathlib.Path(sys.argv[1])
if not p.exists():
    print("service wrapper not found")
else:
    for line in p.read_text(errors="replace").splitlines()[:180]:
        if re.search(r"(TOKEN|API.?KEY|PASSWORD|SECRET|CREDENTIAL)",line,re.I):
            print("[REDACTED sensitive line]")
        else:
            print(line)
PY
echo "=== End read-only audit ==="
 2>/dev/null || true)"
if [ -n "$OLLAMA_PIDS" ]; then
  while IFS= read -r PID; do
    [ -n "$PID" ] || continue
    ps -p "$PID" -o pid=,ppid=,lstart=,etime=,rss=,command= 2>/dev/null || true
    launchctl procinfo "$PID" 2>&1 | head -n 45 || true
  done <<EOF_PIDS
$OLLAMA_PIDS
EOF_PIDS
else
  echo "No exact Homebrew Ollama serve process found"
fi
echo "--- Homebrew Ollama service status ---"
if command -v brew >/dev/null 2>&1; then brew services list 2>/dev/null | grep -i ollama || true; fi
echo "--- launchd job ---"
UID_NOW="$(id -u)"
launchctl list 2>/dev/null | grep -i ollama || true
launchctl print "gui/$UID_NOW/com.ioant.openclaw.ollama" 2>/dev/null | grep -E 'state =|path =|program =|arguments =|pid =|last exit code|KeepAlive|RunAtLoad|throttle|runs =|last exit' | head -n 50 || true
echo "--- LaunchAgent plist metadata ---"
python3 - "$HOME/Library/LaunchAgents" <<'PY'
import pathlib,plistlib,sys
root=pathlib.Path(sys.argv[1])
for path in root.glob("*ollama*.plist"):
    try:
        data=plistlib.loads(path.read_bytes())
        print("PLIST",path.name,"Label=",data.get("Label"),"Program=",data.get("Program"),"ProgramArguments=",data.get("ProgramArguments"),"KeepAlive=",data.get("KeepAlive"),"RunAtLoad=",data.get("RunAtLoad"),"ThrottleInterval=",data.get("ThrottleInterval"))
        env=data.get("EnvironmentVariables",{})
        if env: print("EnvironmentVariableNames=",sorted(env.keys()))
    except Exception as error:
        print("PLIST_ERROR",path.name,type(error).__name__)
PY
echo "--- service wrapper (sensitive assignments redacted) ---"
python3 - "$HOME/Library/Application Support/ioant-openclaw-ops/ollama/ollama-service.sh" <<'PY'
import pathlib,re,sys
p=pathlib.Path(sys.argv[1])
if not p.exists():
    print("service wrapper not found")
else:
    for line in p.read_text(errors="replace").splitlines()[:180]:
        if re.search(r"(TOKEN|API.?KEY|PASSWORD|SECRET|CREDENTIAL)",line,re.I):
            print("[REDACTED sensitive line]")
        else:
            print(line)
PY
echo "=== End read-only audit ==="
