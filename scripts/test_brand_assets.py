"""Verify the selected lavender brand in every tracked PNG/SVG and embedded popup/guide.
Uses only standard library; all PNGs are 8-bit filter-0 RGB/RGBA.
"""
from pathlib import Path
import struct, zlib, re, base64
root=Path(__file__).resolve().parents[1]
assets=root/"Resources/AppIcons"
svg=(assets/"ioant-clip.svg").read_text()
assert svg==(root/"Website/assets/clip.svg").read_text()
for token in ("#F4EDFE","#E0D9FC","#48337C","#371F6E","#BC90FD","A286 286","M746 390H908L768 578H606Z"):
    assert token in svg,token
def check(path,n,channels,inset):
    data=path.read_bytes()
    assert data[:8]==b"\x89PNG\r\n\x1a\n"
    i=8; idat=bytearray()
    while i<len(data):
        size=struct.unpack_from(">I",data,i)[0]
        kind=data[i+4:i+8]; payload=data[i+8:i+8+size]
        assert zlib.crc32(kind+payload)==struct.unpack_from(">I",data,i+8+size)[0],path
        if kind==b"IHDR":assert struct.unpack(">IIBBBBB",payload)==(n,n,8,2 if channels==3 else 6,0,0,0),path
        if kind==b"IDAT":idat.extend(payload)
        i+=12+size
    raw=zlib.decompress(idat); stride=n*channels+1
    assert len(raw)==n*stride and all(raw[y*stride]==0 for y in range(n)),path
    def pix(x,y):
        x=int((inset+x*(1024-2*inset)/1024)*n/1024)
        y=int((inset+y*(1024-2*inset)/1024)*n/1024)
        offset=y*stride+1+x*channels
        return tuple(raw[offset:offset+channels])
    if n>=32:
        bg=pix(492,530); c=pix(210,530); bar=pix(750,470)
        assert bg[0]>=224 and bg[1]>=217 and bg[2]>=252,(path,bg)
        assert c[0]<=80 and c[1]<=60 and c[2]<=140,(path,c)
        assert bar[:3]==(188,144,253),(path,bar)
    if channels==4: assert raw[1:5]==b"\0\0\0\0",path
for n in (16,32,64,128,256,512,1024):check(assets/f"macOS.xcassets/AppIcon.appiconset/AppIcon-{n}.png",n,4,48)
check(assets/"iOS.xcassets/AppIcon.appiconset/AppIcon-1024.png",1024,3,0)
for n in (16,32,48,128):check(root/f"BrowserExtension/Icons/icon-{n}.png",n,4,16)
popup=(root/"BrowserExtension/Popup/popup.html").read_text()
b64=re.search(r'data:image/png;base64,([A-Za-z0-9+/=]+)',popup)[1]
assert base64.b64decode(b64)==(root/"BrowserExtension/Icons/icon-48.png").read_bytes()
for loc in ("en","zh-Hans","zh-Hant","ja","ko"):
    guide=(root/f"Website/guide/{loc}.html").read_text()
    assert 'class="guide-brand-mark"' in guide and '#BC90FD' in guide
assert 'image: "ClipMenuBarMark"' in (root/"App/Bootstrap/ClipApp.swift").read_text()
print("BRAND_ASSETS_PASS 12 PNGs, native menu bar mark, website SVG, 5 offline guides and inline popup")

# Settings uses the actual approved icon, not a substitute or theme-tinted symbol.
brand=root/"App/Resources/Brand.xcassets/ClipBrandLogo.imageset/ClipBrandLogo.png"
assert brand.read_bytes()==(assets/"iOS.xcassets/AppIcon.appiconset/AppIcon-1024.png").read_bytes()
settings=(root/"App/Features/Settings/AppSettingsView.swift").read_text()
assert settings.index("SettingsBrandHeader()") < settings.index('ModalSection(title: "settings.language")')
header=(root/"App/Features/Settings/SettingsBrandHeader.swift").read_text()
assert 'Image("ClipBrandLogo")' in header and '.renderingMode(.original)' in header
print("SETTINGS_BRAND_PASS exact approved artwork and header placement")
