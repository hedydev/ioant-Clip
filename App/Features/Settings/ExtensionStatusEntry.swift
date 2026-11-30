import SwiftUI

/// Compact status based on actual local evidence, never an inferred Chrome
/// install/enable state. The detailed sheet has the same status resolver.
struct ExtensionStatusEntry: View {
    @EnvironmentObject private var language: LanguagePreferences
    @Environment(\.scenePhase) private var phase
    @StateObject private var model = ExtensionStatusModel()
    @Binding var showingDetails: Bool

    var body: some View {
        Button { showingDetails = true } label: {
            #if os(macOS)
            HStack(alignment: .top, spacing: LayoutMetrics.small) {
                Image(systemName: "puzzlepiece")
                    .foregroundStyle(.secondary)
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
            Image(systemName: "puzzlepiece")
                .overlay(alignment: .topTrailing) {
                    Circle().fill(model.safariColor).frame(width: 7, height: 7)
                        .offset(x: 3, y: -2)
                }
            #endif
        }
        .buttonStyle(.plain)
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
