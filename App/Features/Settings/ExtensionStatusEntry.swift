import SwiftUI

/// Compact status based on actual local evidence, never an inferred Chrome
/// install/enable state. The detailed sheet has the same status resolver.
struct ExtensionStatusEntry: View {
    @EnvironmentObject private var language: LanguagePreferences
    @Environment(\.scenePhase) private var phase
    @Environment(\.clipTheme) private var theme
    @StateObject private var model = ExtensionStatusModel()
    @Binding var showingDetails: Bool

    var body: some View {
        Button { showingDetails = true } label: {
            #if os(macOS)
            HStack(alignment: .top, spacing: LayoutMetrics.small) {
                Image(systemName: "safari")
                    .font(.system(size: ClipControlMetrics.actionSymbol, weight: .medium))
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(theme.action)
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: language.localized("settings.extensions"))
                        .font(.subheadline.weight(.medium))
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Circle().fill(model.safariColor).frame(width: 6, height: 6)
                        Text(verbatim: "Safari · " + language.localized(model.safari.label))
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Circle().fill(model.chromeRecentlyConnected ? Color.green : Color.secondary).frame(width: 6, height: 6)
                        Text(verbatim: "Chrome · " + language.localized(model.chromeSummary))
                    }
                    HStack(alignment:.firstTextBaseline,spacing:4) {
                        Circle().fill(model.shareEvidence != nil && model.shareEmbedded ? Color.green : Color.secondary).frame(width:6,height:6)
                        Text(verbatim:"Share · " + language.localized(model.shareEmbedded ? "settings.extensions.shareAvailable" : "settings.extensions.notEmbedded"))
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            }
            .padding(.horizontal, LayoutMetrics.medium)
            .padding(.vertical, LayoutMetrics.small)
            .contentShape(Rectangle())
            #else
            // Match the adjacent native toolbar symbols. Keep the status
            // indicator inside the label's measured bounds: a negative
            // offset can be clipped by UIKit's toolbar button mask.
            Image(systemName: "safari")
                .font(.system(size: 18, weight: .medium))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(theme.action)
                .frame(width: 28, height: 24)
                .overlay(alignment: .topTrailing) {
                    Circle()
                        .fill(model.safariColor)
                        .frame(width: 6, height: 6)
                        .padding(1)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            #endif
        }
        #if os(macOS)
        .buttonStyle(.plain)
        #endif
        .accessibilityIdentifier("clip-extension-status")
        .accessibilityLabel(Text(verbatim: language.localized("settings.extensions")))
        .accessibilityValue(Text(verbatim: language.localized(model.safari.label)))
        .task { await model.refresh() }
        #if os(macOS)
        .task(id: phase) {
            guard phase == .active else { return }
            while !Task.isCancelled {
                model.refreshChrome()
                do { try await Task.sleep(for: .seconds(5)) }
                catch { return }
            }
        }
        #endif
        .onChange(of: phase) { _, next in
            if next == .active { Task { await model.refresh() } }
        }
        .onChange(of: showingDetails) { _, opened in
            if !opened { Task { await model.refresh() } }
        }
    }
}
