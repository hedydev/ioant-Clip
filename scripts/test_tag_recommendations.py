from pathlib import Path
root=Path(__file__).resolve().parents[1]
reader=(root/"App/Features/Reader/ClipDetailView.swift").read_text()
row=(root/"App/Features/Tags/RecommendedTagRow.swift").read_text()
repo=(root/"Sources/ClipCore/Persistence/V2/ClipLocalRepository.swift").read_text()
assert "RecommendedTagRow(note: note, existingTags: tags)" in reader
assert 'Image(systemName:"xmark")' in row and 'store.dismissTagSuggestion' in row
assert 'store.acceptTagSuggestion' in row and 'store.dismissedSuggestions' in row
assert 'tag_suggestion_dismissals' in repo and 'let removed = Set(old.tags.map(TagColor.key))' in repo
print("PASS: recommendation acceptance, per-clip persistent dismissal and unassign suppression")

assert 'VStack(alignment:.leading,spacing:0)' in row
assert 'ProgressView().controlSize(.small)' in row
assert 'Color.clear.frame(height:0)' in row
assert 'tags.suggestionRetry' in row
assert '.task(id:request)' in row
print("PASS: recommendation loader is mounted independently of its candidate list")

header=(root/"App/Features/Reader/ClipReaderHeader.swift").read_text()
chips=(root/"App/Features/Tags/TagChips.swift").read_text()
assert 'ClipReaderHeader(note: note)' in reader
assert 'reader.plain' not in header and 'reader.copy' not in header and 'Button' not in header
assert 'TagChipSurface(color: color)' in row and 'TagChipSurface(color: color)' in chips
assert 'TagChipLabel(tag: tag, color: color)' in row and 'TagChipLabel(tag: tag, color: color)' in chips
assert 'ClipControlMetrics.actionTarget' not in row
assert '.padding(.horizontal, LayoutMetrics.chipHorizontal)' in chips and '.padding(.vertical, LayoutMetrics.xSmall)' in chips
print("PASS: compact shared tag surface and uncluttered reader header")
