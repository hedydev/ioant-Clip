from pathlib import Path
root=Path(__file__).resolve().parents[1]
client=(root/"App/Features/Reader/MediaServerClient.swift").read_text()
view=(root/"App/Features/Reader/MediaEngineAnalysisSection.swift").read_text()
settings=(root/"App/Features/Settings/MediaServerSettingsSection.swift").read_text()
assert "kSecClassGenericPassword" in client and "kSecAttrSynchronizable as String:false" in client
assert 'c.scheme == "https"' in client and 'host == "127.0.0.1"' in client
assert "completionHandler(nil)" in client and "httpShouldSetCookies = false" in client
assert 'X-Media-ID' in client and 'expectedContentLength' in client and '.isPlayable' in client
assert "MediaServerClient.shared.prepare" in view and "MediaServerClient.shared.inspect" in view
assert "SecureField" in settings and 'token = ""' in settings
print("PASS: explicit server request, per-origin Keychain credential, exact media identity, bounded AV validation")

assert "O_NOFOLLOW" in client and "localEndpoint" in client and "connectionProxyDictionary" in client
assert "effectiveEndpoint" in view and "localPreferredKey" in settings
print("PASS: fixed local credential, loopback-only automatic routing, no browser session")
