"""Synthetic, original audio/video only; no internet or existing service credentials."""
import http.server,json,os,pathlib,secrets,shutil,subprocess,sys,tempfile,threading
source="https://www.youtube.com/watch?v=aaaaaaaaaaa"
with tempfile.TemporaryDirectory(prefix="clip-native-playback-") as d:
    root=pathlib.Path(d)
    movie=root/"fixture.mp4"
    ffmpeg=shutil.which("ffmpeg")
    if not ffmpeg:raise SystemExit("FFMPEG_REQUIRED")
    subprocess.run([ffmpeg,"-hide_banner","-loglevel","error","-nostdin","-f","lavfi","-i","testsrc2=size=320x240:rate=24","-f","lavfi","-i","sine=frequency=440:sample_rate=44100","-t","3","-c:v","libx264","-c:a","aac","-movflags","+faststart",str(movie)],check=True,timeout=30)
    token=secrets.token_urlsafe(32)
    class Handler(http.server.BaseHTTPRequestHandler):
        def log_message(self,*args):pass
        def authorized(self):return self.headers.get("Authorization")=="Bearer "+token
        def send(self,code,mime,data,extra=()):
            self.send_response(code);self.send_header("Content-Type",mime)
            self.send_header("Content-Length",str(len(data)))
            for k,v in extra:self.send_header(k,v)
            self.end_headers();self.wfile.write(data)
        def do_GET(self):
            if not self.authorized() or self.path!="/v1/capabilities":return self.send(401,"application/json",b"{}")
            self.send(200,"application/json",json.dumps({"version":1,"ok":True,"result":{"serverProtocol":1,"extractorAvailable":True,"cookies":False,"prepareAvailable":True,"operations":["inspect","prepare"]}}).encode())
        def do_POST(self):
            if not self.authorized() or self.path!="/v1/prepare":return self.send(401,"application/json",b"{}")
            n=int(self.headers.get("Content-Length",0))
            if not 0<n<1024 or json.loads(self.rfile.read(n))!={"sourceURL":source}:return self.send(400,"application/json",b"{}")
            self.send(200,"video/mp4",movie.read_bytes(),[("X-Media-ID","aaaaaaaaaaa"),("X-Media-Provider","youtube")])
    with http.server.ThreadingHTTPServer(("127.0.0.1",0),Handler) as server:
        t=threading.Thread(target=server.serve_forever);t.start()
        try:
            subprocess.run([sys.argv[1],f"http://127.0.0.1:{server.server_port}",source],input=token+"\n",text=True,check=True,timeout=40)
        finally:server.shutdown();t.join()
