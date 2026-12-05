#!/usr/bin/env python3
import json
import re
from pathlib import Path
root=Path(__file__).resolve().parents[1]
m=json.loads((root/"docs/app-store/metadata.json").read_text())
assert m["bundleId"]=="com.ioant.clip"
versions=re.findall(r"^\s*MARKETING_VERSION:\s*['\"]([0-9]+\.[0-9]+\.[0-9]+)['\"]\s*$",(root/"project.yml").read_text(),re.M)
assert versions==[m["version"]], "Metadata and build version must match"
assert m["version"]=="1.0.0"
assert m["status"]=="draft-pending-runtime-and-owner-approval"
assert m["pro"]["price"] is None
assert set(m["localizations"])=={"en-US","zh-Hans","zh-Hant","ja","ko"}
for locale,v in m["localizations"].items():
    for field,limit in (("subtitle",30),("promotionalText",170),("description",4000)):
        assert 0<len(v[field])<=limit,(locale,field)
    assert 0<len(v["keywords"].encode("utf-8"))<=100,locale
    assert all(word.strip()==word and word for word in v["keywords"].split(","))
    print(locale,"metadata length checks passed")
print("Draft metadata only; no Apple writes")
