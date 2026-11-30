"""Only inspect canonical public source metadata for the reported Call Me Maybe clip."""
import http.client,json,os,pathlib,re,sqlite3,stat,urllib.parse
support=pathlib.Path.home()/"Library/Application Support"
db=support/"ioant-Clip-V2/library-v2.sqlite3"
with sqlite3.connect(db.resolve().as_uri()+"?mode=ro",uri=True,timeout=3) as c:
    c.execute("PRAGMA query_only=ON")
    rows=c.execute("""SELECT DISTINCT p.source FROM clip_parts p JOIN clips c ON c.id=p.note_id
       WHERE lower(c.title) LIKE '%call me maybe%' AND p.source IS NOT NULL LIMIT 10""").fetchall()
ids=set()
for (value,) in rows:
    try:
        u=urllib.parse.urlsplit(value)
        if u.scheme!="https" or u.username or u.password or u.port not in (None,443):continue
        if u.hostname=="youtu.be":vid=u.path.strip("/")
        elif u.hostname in ("youtube.com","www.youtube.com","m.youtube.com") and u.path=="/watch":
            v=urllib.parse.parse_qs(u.query).get("v",[]);vid=v[0] if len(v)==1 else ""
        else:continue
        if re.fullmatch(r"[A-Za-z0-9_-]{11}",vid):ids.add(vid)
    except ValueError:continue
print("REPORTED_MEDIA_SOURCE_COUNT",len(ids),flush=True)
if len(ids)!=1:
    print("REPORTED_MEDIA_SOURCE_UNCONFIRMED",flush=True)
    raise SystemExit(0)
p=support/"ioant-Clip/Plugins/MediaEngine/Server/token"
fd=os.open(p,os.O_RDONLY|os.O_NOFOLLOW)
with os.fdopen(fd) as f:
    s=os.fstat(f.fileno())
    if not stat.S_ISREG(s.st_mode) or s.st_uid!=os.getuid() or s.st_mode & 0o077:raise SystemExit("UNSAFE_LOCAL_TOKEN")
    token=f.read(128).strip()
if not re.fullmatch(r"[A-Za-z0-9_-]{43}",token):raise SystemExit("INVALID_LOCAL_TOKEN")
vid=next(iter(ids))
conn=http.client.HTTPConnection("127.0.0.1",18765,timeout=90)
try:
    conn.request("POST","/v1/inspect",json.dumps({"sourceURL":"https://www.youtube.com/watch?v="+vid}),{"Authorization":"Bearer "+token,"Content-Type":"application/json"})
    r=conn.getresponse();data=r.read(65537)
    if len(data)>65536:raise SystemExit("REPLY_LIMIT")
    obj=json.loads(data)
    if r.status==200 and obj.get("ok") and obj.get("result",{}).get("videoID")==vid:
        print("REPORTED_MEDIA_INSPECT_AVAILABLE",obj["result"].get("heights"),flush=True)
    else:
        error=obj.get("error","UNKNOWN")
        print("REPORTED_MEDIA_INSPECT_BLOCKED",error if isinstance(error,str) and re.fullmatch(r"[A-Z_]{1,64}",error) else "UNKNOWN",flush=True)
finally:conn.close()
