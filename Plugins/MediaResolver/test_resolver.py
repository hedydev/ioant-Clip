import unittest
from resolver import *
VID="dQw4w9WgXcQ"
URL="https://www.youtube.com/watch?v="+VID
ROW={"vcodec":"avc1.64001f","acodec":"mp4a.40.2","height":720,"protocol":"https","ext":"mp4","url":"https://r1.googlevideo.com/videoplayback?sig=synthetic"}
def fixture():
    return {"id":VID,"title":"fixture","duration":42,"formats":[dict(ROW),{"vcodec":"avc1","acodec":"none","height":1080}]}
class Contract(unittest.TestCase):
    def test_exact_identity(self):
        for url in ("https://youtu.be/"+VID,"https://www.youtube.com/shorts/"+VID,"https://www.youtube.com/embed/"+VID):
            self.assertEqual(canonical(url),("youtube",VID,URL))
        for url in ("https://youtube.com.evil.test/watch?v="+VID,"http://youtube.com/watch?v="+VID,"https://user@youtube.com/watch?v="+VID,"https://www.youtube.com/playlist?list=X"):
            with self.assertRaises(Failure):canonical(url)
    def test_inspect_no_stream_url(self):
        out=handle({"version":1,"action":"inspect","sourceURL":URL},lambda *a:fixture())
        self.assertEqual(out["heights"],[1080,720])
        self.assertTrue(out["directCandidate"])
        self.assertNotIn("synthetic",json.dumps(out))
        self.assertFalse(out["playbackVerified"])
    def test_resolve_only_explicit(self):
        out=handle({"version":1,"action":"resolve","sourceURL":URL},lambda *a:fixture())
        self.assertEqual(out["playback"]["url"],ROW["url"])
        self.assertTrue(out["playback"]["ephemeral"])
    def test_drm_wrong_identity_and_bad_hosts(self):
        for patch in ({"id":"wrong"},{"has_drm":True},{"availability":"private"}):
            with self.assertRaises(Failure):normalize("youtube",VID,URL,{**fixture(),**patch})
        for patch in ({"url":"https://evil.test/video.mp4"},{"has_drm":True},{"http_headers":{"Cookie":"secret"}},{"acodec":"none"}):
            doc=fixture()
            doc["formats"]=[{**ROW,**patch},{"vcodec":"avc1","height":1080},{"acodec":"aac"}]
            out=normalize("youtube",VID,URL,doc)
            self.assertFalse(out["directCandidate"])
            with self.assertRaises(Failure):normalize("youtube",VID,URL,doc,True)
    def test_tiktok(self):
        vid="7694055979243130130"
        url="https://www.tiktok.com/@xx7tn/video/"+vid
        self.assertEqual(canonical(url),("tiktok",vid,url))
if __name__=="__main__":unittest.main()
