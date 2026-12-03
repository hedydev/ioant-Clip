from pathlib import Path
root=Path(__file__).resolve().parents[1]
pay=(root/"App/Features/Settings/PurchasePaywallView.swift").read_text()
settings=(root/"App/Features/Settings/PurchaseSettingsSection.swift").read_text()
cloud=(root/"App/Features/Sync/SyncSettingsView.swift").read_text()
library=(root/"App/Features/Library/LibraryView.swift").read_text()
sidebar=(root/"App/Features/Library/LibrarySidebar.swift").read_text()
assert 'Image("ClipBrandLogo")' in pay and 'product.displayPrice' in pay
assert 'await purchase.purchase()' in pay and 'await purchase.restore()' in pay
assert 'connectV2Cloud' not in pay and 'performCloudClipAction' not in pay
assert 'PurchasePaywallSheet(entry: .settings' in settings
assert 'PurchasePaywallSheet(entry: .cloudStorage' in cloud
assert 'PurchasePaywallSheet(entry: .clipLimit' in library
assert 'store.captureWaitingForSpace' in library and 'upgradeForLimit' in sidebar
assert 'store.error?.key' in library and 'settings.purchase.localLimitReached' in library
assert 'purchase.configured' in pay and 'settings.purchase.productUnavailable' in pay
assert 'settings.purchase.preview' not in pay+settings and 'settings.purchase.localTestPro' not in pay+settings
print("PASS: branded lifetime paywall, three entry points, real StoreKit operations and separate cloud consent")
