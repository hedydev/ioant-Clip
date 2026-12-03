import SwiftUI

/// Compact status based on actual local evidence, never an inferred Chrome
/// install/enable state. The detailed sheet has the same status resolver.
struct ExtensionStatusEntry: View {
    @EnvironmentObject private var language: LanguagePreferences
    @Environment(\.scenePhase) private var phase
    @Environment(\.clipTheme) private var theme
    @StateObject private var model = ExtensionStatusModel()
    @Binding var showingDetails: Bool
    @State private var initialRefreshComplete = false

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
                    if model.safari != .enabled && model.safari != .checking {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Circle().fill(model.safariColor).frame(width: 6, height: 6)
                            Text(verbatim: "Safari · " + language.localized(model.safari.label))
                        }
                    }
                    if initialRefreshComplete && !model.chromeRecentlyConnected {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Circle().fill(Color.orange).frame(width: 6, height: 6)
                            Text(verbatim: "Chrome · " + language.localized(model.chromeSummary))
                        }
                    }
                    if model.shareStatus != .enabled && model.shareStatus != .checking {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Circle().fill(model.shareColor).frame(width: 6, height: 6)
                            Text(verbatim: "Share · " + language.localized(model.shareSummary))
                        }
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
                    if model.safari != .enabled && model.safari != .checking {
                        Circle()
                            .fill(model.safariColor)
                            .frame(width: 6, height: 6)
                            .padding(1)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
            #endif
        }
        #if os(macOS)
        .buttonStyle(.plain)
        #endif
        .accessibilityIdentifier("clip-extension-status")
        .accessibilityLabel(Text(verbatim: language.localized("settings.extensions")))
        .accessibilityValue(Text(verbatim: language.localized(model.safari.label)))
        .task {
            await model.refresh()
            initialRefreshComplete = true
        }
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
