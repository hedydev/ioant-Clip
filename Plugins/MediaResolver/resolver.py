#!/usr/bin/env python3
"""Independent optional Clip media resolver. No ADS imports, database, browser, or downloads."""
from __future__ import annotations
import importlib.util
import json
import math
import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time
from urllib.parse import parse_qs,urlsplit

MAX_OUTPUT=6_000_000
YT_ID=re.compile(r"[A-Za-z0-9_-]{11}\Z")
TT_PATH=re.compile(r"/@([A-Za-z0-9_.-]{2,32})/video/([0-9]{12,25})/?\Z")
CDN={"youtube":("googlevideo.com",),"tiktok":("tiktokcdn.com","tiktokcdn-us.com","tiktokcdn-eu.com","tiktokv.com","muscdn.com","byteoversea.com")}
class Failure(Exception): pass

# Adapted from ADS social_video.canonical_social_video at 8a62066.
def canonical(value):
    if not isinstance(value,str) or not 1<=len(value)<=1024:
        raise Failure("INVALID_SOURCE")
    try:
        u=urlsplit(value.strip())
        if u.scheme!="https" or u.username or u.password or u.port not in (None,443):
            raise ValueError()
        host=u.hostname
        if host in ("youtube.com","www.youtube.com","m.youtube.com","youtu.be","www.youtube-nocookie.com"):
            if host=="youtu.be": vid=u.path.strip("/")
            elif u.path=="/watch" and host!="www.youtube-nocookie.com":
                values=parse_qs(u.query).get("v",[])
                vid=values[0] if len(values)==1 else ""
            elif re.fullmatch(r"/(?:shorts|live|embed)/[A-Za-z0-9_-]{11}/?",u.path):
                vid=u.path.strip("/").split("/")[1]
            else: vid=""
            if YT_ID.fullmatch(vid):
                return "youtube",vid,"https://www.youtube.com/watch?v="+vid
        if host in ("tiktok.com","www.tiktok.com","m.tiktok.com"):
            match=TT_PATH.fullmatch(u.path)
            if match:
                handle,vid=match.groups()
                return "tiktok",vid,"https://www.tiktok.com/@"+handle+"/video/"+vid
    except (ValueError,TypeError):
        pass
    raise Failure("UNSUPPORTED_SOURCE")

def capabilities():
    return {"providers":["youtube","tiktok"],"operations":["inspect","resolve"],
            "extractorAvailable":importlib.util.find_spec("yt_dlp") is not None,
            "downloads":False,"cookies":False}

def classify(raw):
    s=raw[:65536].decode("utf-8","replace").lower()
    if any(v in s for v in ("drm","protected content")): return "PROTECTED_MEDIA"
    if any(v in s for v in ("captcha","sign in","log in","private video","age-restricted","verify to continue")): return "AUTHORIZATION_REQUIRED"
    if any(v in s for v in ("http error 429","too many requests")): return "RATE_LIMITED"
    if any(v in s for v in ("http error 403","http error 401","access denied")): return "ACCESS_DENIED"
    if any(v in s for v in ("timeout","timed out","proxy error")): return "NETWORK_ERROR"
    return "EXTRACTOR_FAILED"

# Same user-enabled loopback proxy convention as ADS; read only.
def system_proxy():
    if sys.platform!="darwin": return None
    try:
        result=subprocess.run(["/usr/sbin/scutil","--proxy"],capture_output=True,text=True,timeout=5,check=False)
        values=dict(re.findall(r"^\s*(HTTPSEnable|HTTPSProxy|HTTPSPort)\s*:\s*([^\s]+)\s*$",result.stdout,re.M))
        port=int(values.get("HTTPSPort","0"))
        if values.get("HTTPSEnable")=="1" and values.get("HTTPSProxy") in ("localhost","127.0.0.1","::1") and 1<=port<=65535:
            return "http://127.0.0.1:"+str(port)
    except (OSError,ValueError,subprocess.TimeoutExpired): pass
    return None

def extract(source,provider):
    if not capabilities()["extractorAvailable"]: raise Failure("EXTRACTOR_UNAVAILABLE")
    argv=[sys.executable,"-m","yt_dlp","--ignore-config","--no-playlist","--no-cache-dir",
          "--no-warnings","--skip-download","--no-write-info-json","--no-write-thumbnail",
          "--no-write-description","--no-write-subs","--no-write-auto-subs",
          "--socket-timeout","12","--retries","0","--fragment-retries","0","--dump-single-json"]
    node=shutil.which("node")
    if provider=="youtube" and node: argv+=["--js-runtimes","node:"+node]
    proxy=system_proxy()
    if proxy: argv+=["--proxy",proxy]
    argv+=["--",source]
    with tempfile.TemporaryDirectory(prefix="clip-resolver-") as td, tempfile.TemporaryFile() as out, tempfile.TemporaryFile() as err:
        env={"PATH":os.environ.get("PATH","/usr/bin:/bin"),"HOME":td,"TMPDIR":td,"PYTHONDONTWRITEBYTECODE":"1","LANG":"en_US.UTF-8"}
        proc=subprocess.Popen(argv,stdin=subprocess.DEVNULL,stdout=out,stderr=err,cwd=td,env=env,start_new_session=True)
        try:
            end=time.monotonic()+65
            while proc.poll() is None:
                if time.monotonic()>end: raise Failure("EXTRACTOR_TIMEOUT")
                if os.fstat(out.fileno()).st_size>MAX_OUTPUT or os.fstat(err.fileno()).st_size>256_000: raise Failure("EXTRACTOR_OUTPUT_LIMIT")
                time.sleep(.1)
            if os.fstat(out.fileno()).st_size>MAX_OUTPUT or os.fstat(err.fileno()).st_size>256_000: raise Failure("EXTRACTOR_OUTPUT_LIMIT")
            if proc.returncode:
                err.seek(0);raise Failure(classify(err.read(65536)))
            out.seek(0)
            try: return json.loads(out.read(MAX_OUTPUT+1))
            except (ValueError,UnicodeError): raise Failure("INVALID_EXTRACTOR_RESULT") from None
        finally:
            if proc.poll() is None:
                try: os.killpg(proc.pid,signal.SIGKILL)
                except ProcessLookupError: pass
                proc.wait()

def integer(v,low,high):
    return v if type(v) is int and low<=v<=high else None
def text(v,limit):
    return " ".join(v.split())[:limit] if isinstance(v,str) else None
def has_codec(v):
    return isinstance(v,str) and v not in ("none","unknown","")
def trusted_stream(provider,value):
    if not isinstance(value,str) or not 1<=len(value)<=8192:return False
    try:
        u=urlsplit(value)
        return (u.scheme=="https" and not u.username and not u.password and u.port in (None,443)
                and any(u.hostname==d or (u.hostname or "").endswith("."+d) for d in CDN[provider]))
    except ValueError:return False

def normalize(provider,vid,source,doc,resolve=False):
    if not isinstance(doc,dict) or doc.get("id")!=vid: raise Failure("SOURCE_ID_MISMATCH")
    if doc.get("is_live") or doc.get("live_status") in ("is_live","is_upcoming"): raise Failure("LIVE_UNSUPPORTED")
    if doc.get("availability") in ("private","needs_auth","subscriber_only","premium_only"): raise Failure("AUTHORIZATION_REQUIRED")
    if doc.get("has_drm"): raise Failure("PROTECTED_MEDIA")
    rows=doc.get("formats")
    if not isinstance(rows,list): raise Failure("NO_FORMATS")
    heights=set();audio=False;muxed=[]
    for row in rows[:400]:
        if not isinstance(row,dict) or row.get("has_drm"):continue
        v,a=has_codec(row.get("vcodec")),has_codec(row.get("acodec"))
        h=integer(row.get("height"),144,4320)
        if v and h:heights.add(h)
        audio|=a
        if not (v and a and h and row.get("protocol")=="https" and row.get("ext")=="mp4" and trusted_stream(provider,row.get("url"))):continue
        if not str(row.get("vcodec","")).startswith(("avc1","h264")) or not str(row.get("acodec","")).startswith(("mp4a","aac")):continue
        headers=row.get("http_headers") or {}
        if not isinstance(headers,dict) or any(k.lower() not in ("user-agent","accept","accept-language","sec-fetch-mode") for k in headers):continue
        muxed.append((h,row["url"]))
    if not heights or not audio: raise Failure("NO_FORMATS")
    duration=doc.get("duration")
    if type(duration) not in (int,float) or not math.isfinite(duration) or not 0<duration<=604800:duration=None
    info={"provider":provider,"videoID":vid,"sourceURL":source,"title":text(doc.get("title"),500),
          "duration":round(duration) if duration is not None else None,"heights":sorted(heights,reverse=True),
          "hasAudio":audio,"directCandidate":bool(muxed),"requiresSeparateTracks":not bool(muxed),
          "playbackVerified":False}
    if resolve:
        if not muxed: raise Failure("NO_NATIVE_DIRECT_STREAM")
        # Explicit resolve only. Never include this ephemeral URL in inspect or logs.
        h,url=max(muxed,key=lambda r:r[0])
        info["playback"]={"url":url,"height":h,"ephemeral":True}
    return info

def handle(req,extractor=extract):
    if not isinstance(req,dict) or req.get("version")!=1 or set(req)-{"version","action","sourceURL"}:
        raise Failure("INVALID_REQUEST")
    action=req.get("action")
    if action=="capabilities":return capabilities()
    if action not in ("inspect","resolve"):raise Failure("UNSUPPORTED_ACTION")
    provider,vid,source=canonical(req.get("sourceURL"))
    return normalize(provider,vid,source,extractor(source,provider),resolve=action=="resolve")

def main():
    try:
        raw=sys.stdin.buffer.read(16_385)
        if len(raw)>16_384:raise Failure("REQUEST_LIMIT")
        result=handle(json.loads(raw))
        reply={"version":1,"ok":True,"result":result}
    except Failure as exc:reply={"version":1,"ok":False,"error":str(exc)}
    except (OSError,ValueError,TypeError,OverflowError):reply={"version":1,"ok":False,"error":"RESOLVER_FAILED"}
    print(json.dumps(reply,ensure_ascii=False,allow_nan=False))
if __name__=="__main__":main()
