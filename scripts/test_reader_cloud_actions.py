from pathlib import Path
root=Path(__file__).resolve().parents[1]
detail=(root/"App/Features/Reader/ClipDetailView.swift").read_text()
lib=(root/"App/Features/Library/LibraryView.swift").read_text()
sidebar=(root/"App/Features/Library/LibrarySidebar.swift").read_text()
collapse=(root/"App/Features/Reader/ReaderCollapsingHeader.swift").read_text()
web=(root/"App/Platform/WebKit/PreviewWebView.swift").read_text()
toolbar=detail.split("private func readerActions",1)[1].split("private enum ReaderTab",1)[0]
assert toolbar.index('requestCloud(note.id)')<toolbar.index('editing = note')<toolbar.index('ClipExportMenu(note: note)')<toolbar.index('requestDelete(note.id)')
assert 'ReaderCollapsingHeader(progress: scrollOffset / 160)' in detail
assert 'height*(1-fraction)' in collapse and 'onScrollGeometryChange' in collapse
assert 'observe(\\.contentOffset' in web and 'scroll.isDragging || scroll.isDecelerating' in web
assert 'mode == .original ? readerScroll : nil' in detail
assert 'PurchasePaywallSheet(entry: .cloudStorage' in lib
route=lib.split('private func requestClipCloud',1)[1].split('var body:',1)[0]
assert route.index('!store.permitsCloudActivation')<route.index('store.cloudAvailable')
assert 'store.verifiedCloudAccount == account' in route
assert 'prepareCloudConfirmation(action,ids:ids)' in route
assert 'confirmation = .cloud(exact)' in route and 'performCloudClipAction' not in route
assert 'cloudActions(id:note.id,state:store.activeCloudAccount == nil ? nil : cloudStates[note.id])' in sidebar
assert 'requestCloud(.publish,[id])' in sidebar and 'requestCloud(.withdraw,[id])' in sidebar
print("PASS: reader collapse, native scroll observation, toolbar ordering and shared guarded iCloud entry points")
