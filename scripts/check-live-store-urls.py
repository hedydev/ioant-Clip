#!/usr/bin/env python3
"""Unauthenticated, read-only HTTPS website check. Never deploy or change DNS."""
import urllib.request, urllib.error, ssl, re, hashlib
urls=[("https://clip.ioant.com/","ioant"),("https://clip.ioant.com/privacy.html","Privacy policy"),("https://clip.ioant.com/support.html","Support")]
fail=0
for url,needle in urls:
    try:
        req=urllib.request.Request(url,headers={"User-Agent":"ioant-Clip Release URL Check/1.0"})
        with urllib.request.urlopen(req,timeout=15,context=ssl.create_default_context()) as r:
            body=r.read(1048577)
            ok=r.status==200 and r.url==url and len(body)<=1048576 and needle.lower() in body.decode("utf-8",errors="replace").lower()
            print("WEBSITE_CHECK",url,"http",r.status,"exact_url",r.url==url,"content_match",ok,"sha256",hashlib.sha256(body).hexdigest(),flush=True)
            fail+=not ok
    except Exception as e:
        print("WEBSITE_CHECK_FAILED",url,type(e).__name__,str(e)[:300],flush=True)
        fail+=1
raise SystemExit(int(fail>0))
