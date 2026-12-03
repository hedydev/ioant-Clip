#!/usr/bin/env python3
"""Regenerate the one-request startup script and inline existing logo/CSS."""
from pathlib import Path
import re, base64
root=Path(__file__).resolve().parents[1]/"BrowserExtension"
popup=root/"Popup"
entry="// Generated from localization.js and popup.js. Keep the two sources authoritative.\n"+(popup/"localization.js").read_text()+"\n"+(popup/"popup.js").read_text()
(popup/"popup-entry.js").write_text(entry)
html=(popup/"popup.html").read_text()
css=(popup/"popup.css").read_text()
html,n=re.subn(r'(<style id="popup-critical-css">\n).*?(</style>)',lambda m:m[1]+css+m[2],html,count=1,flags=re.S)
assert n==1
logo=base64.b64encode((root/"Icons/icon-48.png").read_bytes()).decode()
html,n=re.subn(r'(<img class="brand-mark" src=")data:image/png;base64,[A-Za-z0-9+/=]+(")',lambda m:m[1]+"data:image/png;base64,"+logo+m[2],html,count=1)
assert n==1
(popup/"popup.html").write_text(html)
