import SwiftUI

struct ClipReaderHeader: View {
    let note: Note
    var body: some View {
        VStack(alignment: .leading, spacing: LayoutMetrics.small) {
            Text(verbatim: note.title)
                .font(.title2.bold())
                .lineLimit(3)
                .textSelection(.enabled)
                .accessibilityAddTraits(.isHeader)
            ClipTimestampView(date: note.createdAt)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
