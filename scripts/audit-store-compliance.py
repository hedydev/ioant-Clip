#!/usr/bin/env python3
"""Read-only source inventory for App Store age, privacy, and encryption review."""
import re, subprocess
from pathlib import Path
root=Path(__file__).resolve().parents[1]
files=subprocess.check_output(["git","ls-files","-z"],cwd=root).decode().split("\0")
scopes=("App/","Sources/","Extensions/","BrowserExtension/","NativeMessaging/","Config/")
patterns={
 "crypto":r"\b(CryptoKit|CommonCrypto|Security|SecKey\w*|SHA256|SHA512|SHA1|MD5|HMAC|AES|ChaChaPoly|Curve25519|P256|CCCrypt|CCCryptor\w*|crypto\.subtle|createCipher\w*|openssl|encrypt\w*|decrypt\w*)\b",
 "network":r"\b(URLSession|URLRequest|WKWebView|SFSafariViewController|loadHTMLString|loadFileURL|CKContainer|privateCloudDatabase|publicCloudDatabase|sharedCloudDatabase|NWConnection|URLProtocol|XMLHttpRequest|fetch\(|WebSocket|urlopen|requests\.)",
 "web_navigation":r"\b(decidePolicyFor|allowsContentJavaScript|websiteDataStore|openURL|SFSafariApplication|NSWorkspace\.shared\.open|loadHTMLString|loadFileURL|\.load\(URLRequest|tabs\.create|window\.open)",
 "tracking_or_social":r"\b(ATTrackingManager|ASIdentifierManager|advertisingIdentifier|FirebaseAnalytics|Analytics|Sentry|Mixpanel|Amplitude|socialFeed|publicCloudDatabase|sharedCloudDatabase|CLLocationManager|CoreLocation)\b",
}
for category,pattern in patterns.items():
    matches=[]
    for name in sorted(files):
        if not name.startswith(scopes) or not name.endswith((".swift",".js",".py",".plist",".json",".entitlements")):continue
        path=root/name
        if path.is_symlink() or not path.is_file():continue
        for i,line in enumerate(path.read_text(errors="replace").splitlines(),1):
            if re.search(pattern,line,re.I):
                matches.append((name,i,line.strip()[:180]))
    print("COMPLIANCE_CATEGORY",category,"COUNT",len(matches),flush=True)
    for name,i,line in matches:print(f"{name}:{i} {line}",flush=True)
print("DEPENDENCY_MANIFESTS",*[p for p in files if re.search(r"(^|/)(Package\\.swift|Package\\.resolved|Podfile|Cartfile|package-lock\\.json)$",p)],flush=True)
print("SOURCE_ONLY: no user data, no Apple writes; review every match before declarations.",flush=True)
