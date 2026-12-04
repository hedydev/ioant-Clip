#!/usr/bin/env python3
"""Read-only release audit of required-reason API call sites; never read user data."""
from pathlib import Path
import re
ROOT=Path(__file__).resolve().parents[1]
patterns={
 "preferences":r"\b(UserDefaults|@AppStorage|CFPreferences)\b",
 "file_timestamps":r"\b(creationDateKey|contentModificationDateKey|contentAccessDateKey|creationDate|modificationDate|fileModificationDate|fileCreationDate|fstat|lstat|stat|stat64|getattrlist)\b",
 "disk_space":r"\b(volumeAvailableCapacity\w*|volumeTotalCapacity\w*|systemFreeSize|systemSize|statfs|statvfs|fstatfs|fstatvfs|attributesOfFileSystem)\b",
 "boot_time":r"\b(systemUptime|mach_absolute_time|mach_continuous_time|CACurrentMediaTime|kern\.boottime)\b",
 "keyboard":r"\b(activeInputModes|UITextInputMode)\b",
 "external_services":r"\b(URLSession|CKContainer|StoreKit|AppTransaction|WKWebView|NSWorkspace|SFSafariApplication)\b",
}
for category,pattern in patterns.items():
 print("CATEGORY",category,flush=True)
 count=0
 for folder in ("App","Sources/ClipCore","Extensions"):
  for path in sorted((ROOT/folder).rglob("*.swift")):
   if not path.is_file() or path.is_symlink():continue
   for i,line in enumerate(path.read_text().splitlines(),1):
    if re.search(pattern,line):
     count+=1
     print(str(path.relative_to(ROOT))+":"+str(i),line.strip()[:220],flush=True)
 print("CATEGORY_COUNT",category,count,flush=True)
print("AUDIT_ONLY: source matches are evidence for human reason review, not a complete binary API audit.",flush=True)
