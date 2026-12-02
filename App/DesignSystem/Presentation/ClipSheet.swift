import SwiftUI

/// Common native sheet shell. All feature sheets use this; alerts and
/// confirmation dialogs remain native. A child page can push via NavigationLink.
struct ClipSheet<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @EnvironmentObject private var language: LanguagePreferences
    #if os(iOS)
    @EnvironmentObject private var themePreferences: ThemePreferences
    #endif
    let title: String
    var size: PresentationMetrics.SheetSize = .regular
    let parentSize: CGSize
    var confirmTitle: String = "common.done"
    var showsCancel = false
    var confirmEnabled = true
    var onConfirm: () -> Bool = { true }
    var onConfirmAsync: (() async -> Bool)? = nil
    @State private var confirming = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        let navigation = NavigationStack {
            content()
                .disabled(confirming)
                .navigationTitle(Text(verbatim: language.localized(title)))
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    if showsCancel {
                        ToolbarItem(placement: .cancellationAction) {
                            Button { dismiss() } label: { Text(verbatim: language.localized("common.cancel")) }.disabled(confirming)
                        }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button {
                            guard !confirming else { return }
                            if let onConfirmAsync {
                                confirming = true
                                Task {
                                    let saved = await onConfirmAsync()
                                    confirming = false
                                    if saved { dismiss() }
                                }
                            } else if onConfirm() { dismiss() }
                        } label: {
                            if confirming { ProgressView().controlSize(.small) }
                            else { Text(verbatim: language.localized(confirmTitle)) }
                        }
                        .disabled(!confirmEnabled || confirming)
                    }
                }
        }
        .environment(\.locale, locale)
        .interactiveDismissDisabled(confirming)
        #if os(macOS)
        let bounds = PresentationMetrics.sheetSize(size, parent: parentSize)
        navigation.frame(width: bounds.width, height: bounds.height)
        #else
        navigation
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            // A sheet is its own presentation boundary. Observe the live model
            // here rather than inheriting the presenting window's old preference.
            // nil removes the override so System follows the current device style.
            .preferredColorScheme(themePreferences.appearance.preferredScheme)
            .environment(\.clipTheme, ClipTheme(accent: themePreferences.accent))
            .tint(themePreferences.accent.color)
        #endif
    }
}

/// Shared page body. Content scrolls independently of native navigation and
/// toolbar actions; no double scroll containers or two-column Form layout.
struct ModalScrollPage<Content: View>: View {
    @Environment(\.clipTheme) private var theme
    @ViewBuilder let content: () -> Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: LayoutMetrics.xLarge) {
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            #if os(macOS)
            .padding(PresentationMetrics.desktopPadding)
            #else
            .padding(PresentationMetrics.mobilePadding)
            #endif
        }
        .scrollBounceBehavior(.basedOnSize, axes: .vertical)
        .background(theme.readerSurface)
    }
}

struct ModalSection<Content: View>: View {
    @EnvironmentObject private var language: LanguagePreferences
    let title: String
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: LayoutMetrics.medium) {
            Text(verbatim: language.localized(title)).font(.headline).accessibilityAddTraits(.isHeader)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ModalDescription: View {
    @EnvironmentObject private var language: LanguagePreferences
    let key: String
    var body: some View {
        Text(verbatim: language.localized(key))
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Read the actual presenting window content bounds without changing layout.
struct SheetParentSizeKey: PreferenceKey {
    static var defaultValue = PresentationMetrics.mainDefault
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) { value = nextValue() }
}
