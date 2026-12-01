#!/usr/bin/env python3
from pathlib import Path
p=Path.home()/"Documents/workspace/ioant-localservice/.localservice/builds/a7e19e91676d937d0f07745ebe4d3d4a/build.log"
if p.is_file():
    print(p.read_text(errors="replace")[-4000:])
else:
    print("Old ILS build log unavailable")
