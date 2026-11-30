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
