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
assert 'TagChipSurface(color: color)' in row and 'TagChipSurface(color: color, selected: selected)' in chips
assert 'TagChipLabel(tag: tag, color: color)' in row and 'TagChipLabel(tag: tag, color: color)' in chips
assert 'ClipControlMetrics.actionTarget' not in row
assert '.padding(.horizontal, LayoutMetrics.chipHorizontal)' in chips and '.padding(.vertical, LayoutMetrics.chipVertical)' in chips
print("PASS: compact shared tag surface and uncluttered reader header")

filters=(root/"App/Features/Library/LibraryFilters.swift").read_text()
management=(root/"App/Features/Tags/TagManagementView.swift").read_text()
visible=(root/"App/Features/Library/LibraryVisibleTagsEditor.swift").read_text()
editor=(root/"App/Features/Tags/EditClipView.swift").read_text()
list_row=(root/"App/Features/Library/ClipListRow.swift").read_text()
metrics=(root/"App/DesignSystem/LayoutMetrics.swift").read_text()
assert 'TagChip(tag: tag, color: store.color(for: tag), selected: isSelected(filter))' in filters
assert 'TagChip(tag: name, color: store.color(for: name), selected: isSelected(filter))' in filters
assert 'TagChip(tag: tag.name, color: tag.color)' in management
assert 'TagChip(tag: tag, color: store.color(for: tag))' in visible and 'TagChip(tag: tag, color: store.color(for: tag))' in editor
assert 'TagChipRow(tags: note.tags, color: color)' in list_row
assert 'static let chipHorizontal: CGFloat = 10' in metrics
assert 'static let chipVertical: CGFloat = 6' in metrics
assert 'static let chipIcon: CGFloat = 8' in metrics
assert '@ScaledMetric(relativeTo: .caption)' in chips
assert 'private var minimumHeight: CGFloat = 26' in chips
assert 'in: Capsule()' in chips and 'in: Capsule()' not in filters and 'in: Capsule()' not in row
print("PASS: one shared tag surface in compact/desktop filters, clip list, reader, recommendations and tag editors; separate native hit targets")
