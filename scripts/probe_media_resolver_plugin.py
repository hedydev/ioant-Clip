"""Read-only live inspect using ADS's already provisioned interpreter; no installation or download."""
import json, pathlib, subprocess, os
root=pathlib.Path(__file__).resolve().parents[1]
py=pathlib.Path("/Volumes/LunaDrive/DeveloperCache/projects/ioant-ai-drama-studio/venvs/project-service/bin/python")
if not py.is_file():
    print("CLIP_RESOLVER_LIVE_BLOCKED: ADS test interpreter unavailable")
    raise SystemExit(2)
env={**os.environ,"PYTHONDONTWRITEBYTECODE":"1","PATH":"/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"}
plugin=root/"Plugins/MediaResolver/resolver.py"
tests=[("youtube","https://www.youtube.com/watch?v=dQw4w9WgXcQ"),("tiktok","https://www.tiktok.com/@xx7tn/video/7694055979243130130")]
success=0
for provider,url in tests:
    try:
        result=subprocess.run([str(py),str(plugin)],input=json.dumps({"version":1,"action":"inspect","sourceURL":url}),capture_output=True,text=True,timeout=80,env=env)
        reply=json.loads(result.stdout)
        if not reply.get("ok"):
            print("CLIP_RESOLVER_LIVE",provider,"blocked",reply.get("error"),flush=True)
            continue
        info=reply["result"]
        assert info["provider"]==provider and info["heights"] and info["hasAudio"]
        assert "playback" not in info
        print("CLIP_RESOLVER_LIVE",provider,"available",json.dumps({k:info[k] for k in ("videoID","duration","heights","directCandidate","requiresSeparateTracks","playbackVerified")}),flush=True)
        success+=1
    except (OSError,ValueError,subprocess.TimeoutExpired,AssertionError,KeyError):
        print("CLIP_RESOLVER_LIVE",provider,"blocked","PROBE_FAILED",flush=True)
print("CLIP_RESOLVER_LIVE_SUMMARY",success,"of",len(tests),flush=True)
if success!=len(tests):raise SystemExit(2)
