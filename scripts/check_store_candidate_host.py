#!/usr/bin/env python3
"""Read-only host readiness inventory: report counts, never certificate names or secrets."""
import re
import subprocess

def read(*args):
    proc = subprocess.run(args, capture_output=True, text=True, timeout=30, check=True)
    return proc.stdout + "\n" + proc.stderr

def count(raw, prefix):
    return sum(bool(re.match(r'^\s*\d+\)\s+[0-9A-Fa-f]{40}\s+"'+re.escape(prefix), line)) for line in raw.splitlines())

code = read("/usr/bin/security", "find-identity", "-v", "-p", "codesigning")
basic = read("/usr/bin/security", "find-identity", "-v", "-p", "basic")
help_text = read("/usr/bin/xcodebuild", "-help")
print("APPLE_DISTRIBUTION_IDENTITIES="+str(count(code,"Apple Distribution:")))
print("MAC_APP_DISTRIBUTION_IDENTITIES="+str(count(code,"3rd Party Mac Developer Application:")))
print("MAC_INSTALLER_DISTRIBUTION_IDENTITIES="+str(count(basic,"3rd Party Mac Developer Installer:")+count(basic,"Mac Installer Distribution:")))
print("XCODE_APP_STORE_CONNECT_EXPORT_OPTION="+str("app-store-connect" in help_text))
print("XCODE_EXPORT_INSTALLER_SIGNING_OPTION="+str("installerSigningCertificate" in help_text))
print("READ_ONLY_INVENTORY: does not verify team/profile authorization or private-key signing usability")
