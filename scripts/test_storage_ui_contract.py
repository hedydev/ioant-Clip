from pathlib import Path
import re
root=Path(__file__).resolve().parents[1]
library=(root/"App/Features/Library/LibraryView.swift").read_text()
assert ".safeAreaInset(edge: .top" not in library
assert "cloudSummaryText(summary)" in library and "store.clearCloudBatchSummary()" in library
assert "ExtensionSettingsSection()" not in (root/"App/Features/Settings/AppSettingsView.swift").read_text()
for name in ("SyncSettingsView","StorageUsageSection","CloudCatalogSection","CloudQueueSection","CloudStorageToolbarButton"):
    source=(root/"App/Features/Sync"/(name+".swift")).read_text()
    assert not re.search(r'(?:Text|Button|Label)\("(?:sync|common|library)\.',source),name
    assert "language.localized" in source,name
    assert "LocalizedStringKey(" not in source,name
print("PASS: cloud summary alert, storage explicit locale, single extension management entry")
