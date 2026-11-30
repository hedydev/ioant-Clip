import SwiftUI

struct UpdateSection: View {
    @EnvironmentObject private var updates: UpdateController
    @EnvironmentObject private var language: LanguagePreferences
    @Environment(\.openURL) private var openURL

    var body: some View {
        ModalSection(title: "settings.update.title") {
            LabeledContent {
                Text(verbatim: updates.version + " (" + updates.build + ")")
            } label: { Text(verbatim: language.localized("settings.update.installed")) }
            if updates.checking { ProgressView().controlSize(.small) }
            else { ModalDescription(key: updates.status) }
            if let release = updates.release {
                LabeledContent {
                    Text(verbatim: release.version + " (" + String(release.build) + ")")
                } label: { Text(verbatim: language.localized("settings.update.latest")) }
                VStack(alignment: .leading, spacing: LayoutMetrics.small) {
                    Text(verbatim: language.localized("settings.update.notes")).font(.subheadline.weight(.medium))
                    ForEach(Array(release.localizedNotes(language.resolvedLanguage()).enumerated()), id: \.offset) { _, note in
                        Text(verbatim: "• " + note).font(.callout).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Button { if let url = updates.destination() { openURL(url) } } label: {
                    Text(verbatim: language.localized("settings.update.open"))
                }.buttonStyle(.borderedProminent)
                ViewThatFits(in: .horizontal) {
                    HStack { reminderActions }
                    VStack(alignment: .leading) { reminderActions }
                }
            }
            Button { Task { await updates.check(force: true) } } label: {
                Text(verbatim: language.localized("settings.update.check"))
            }
            .disabled(!updates.configured || updates.checking)
            .accessibilityIdentifier("clip-check-updates")
        }
    }
    @ViewBuilder private var reminderActions: some View {
        Button { updates.later() } label: { Text(verbatim: language.localized("settings.update.later")) }
        Button { updates.ignore() } label: { Text(verbatim: language.localized("settings.update.ignore")) }
    }
}
