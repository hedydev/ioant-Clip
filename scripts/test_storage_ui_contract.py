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

overview=(root/"App/Features/Sync/SyncSettingsView.swift").read_text()
advanced=(root/"App/Features/Sync/CloudStorageAccountView.swift").read_text()
assert "localCard\n            cloudCard" in overview
assert overview.count("StorageOverviewCard {")==2
assert 'sync.v2.accountCode' not in overview and 'sync.v2.reserved' not in overview
assert 'sync.v2.accountCode' in advanced and 'sync.v2.reserved' in advanced
assert 'CloudCatalogSection(account: account)' in overview and 'CloudQueueSection(account: account)' in overview
assert 'CloudCleanupSection(account: account)' in advanced
assert 'store.pauseV2Cloud()' in advanced and 'sync.overview.disconnectConfirm' in advanced
print("PASS: two storage cards, separate pages and confirmed disconnect")
