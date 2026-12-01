from pathlib import Path
root=Path(__file__).resolve().parents[1]
store=(root/"App/Features/Library/LocalLibraryStore.swift").read_text()
row=(root/"App/Features/Library/ClipListRow.swift").read_text()
icon=(root/"App/Features/Sync/CloudActivityIcon.swift").read_text()
worker=(root/"Sources/ClipCore/Sync/V2/ClipCloudDispatchWorker.swift").read_text()
assert "if let cloudActivity" in row and "else if let cloudState" in row
assert ".symbolEffect(.pulse" in icon and "accessibilityReduceMotion" in icon
assert "cloudActivity?.clipID == note.id" in (root/"App/Features/Library/LibrarySidebar.swift").read_text()
assert "defer { clearCloudActivity() }" in store
assert "await progress?(.checking)" in worker and "await progress?(.committing)" in worker
assert "await progress?(.uploading(completed:completed,total:uploads.count))" in worker
print("PASS: per-clip activity, native reduce-motion-aware animation, real dispatch stages")

button=(root/"App/Features/Sync/CloudStorageToolbarButton.swift").read_text()
extension=(root/"App/Features/Settings/ExtensionStatusEntry.swift").read_text()
assert "if store.cloudConnected {" in button and ".fill(Color.green)" in button
assert ".frame(width: 28, height: 24)" in button and ".frame(width: 6, height: 6)" in button
assert ".overlay(alignment: .topTrailing)" in button and ".offset(" not in button
assert "Color.yellow" not in button and "Color.orange" not in button
assert "store.cloudActivity != nil" in button and "syncing && !reduceMotion" in button
assert "activeCloudAccount == verifiedCloudAccount" in store
assert "verifiedCloudAccount = expected" in store and "verifiedCloudAccount = account" in store
assert "epoch == cloudAccountEpoch, check == cloudIdentityCheck" in store
for name in ("cloudAccountDidChange", "pauseV2Cloud"):
    section=store.split("func "+name+"()",1)[1].split("\n    func ",1)[0]
    assert "verifiedCloudAccount = nil" in section
assert ".fill(model.safariColor)" in extension
print("PASS: verified iCloud toolbar green-only dot, real activity pulse, extension status unchanged")
