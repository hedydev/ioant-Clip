import SwiftUI
import StoreKit

enum PurchaseEntryPoint: Equatable {
    case settings, cloudStorage, clipLimit, markers, tagLimit

    var titleKey: String {
        switch self {
        case .settings: "settings.purchase.paywallTitle"
        case .cloudStorage: "settings.purchase.paywallCloud"
        case .clipLimit: "settings.purchase.paywallLimit"
        case .markers: "settings.purchase.paywallMarkers"
        case .tagLimit: "settings.purchase.paywallTagLimit"
        }
    }
}

struct PurchasePaywallSheet: View {
    let entry: PurchaseEntryPoint
    let parentSize: CGSize

    var body: some View {
        ClipSheet(title: "settings.purchase.title", size: .large, parentSize: parentSize,
                  confirmTitle: "settings.purchase.paywallLater") {
            PurchasePaywallView(entry: entry)
        }
    }
}

private struct PurchasePaywallView: View {
    @EnvironmentObject private var purchase: ClipPurchaseController
    @EnvironmentObject private var store: LocalLibraryStore
    @EnvironmentObject private var language: LanguagePreferences
    @Environment(\.clipTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    let entry: PurchaseEntryPoint
    @ScaledMetric(relativeTo: .callout) private var planWidth: CGFloat = 72

    var body: some View {
        ModalScrollPage {
            VStack(spacing: LayoutMetrics.small) {
                Image("ClipBrandLogo")
                    .renderingMode(.original).resizable().interpolation(.high).scaledToFit()
                    .frame(width: 64,height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: 15))
                    .accessibilityHidden(true)
                Text(verbatim: "ioant Clip").font(.title3.weight(.medium))
                Text(verbatim: language.localized(entry.titleKey))
                    .font(.title2.weight(.medium))
                    .accessibilityAddTraits(.isHeader)
                Text(verbatim: language.localized("settings.purchase.paywallDescription"))
                    .font(.callout).foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            comparison
            actions
            VStack(spacing: LayoutMetrics.small) {
                ModalDescription(key: "settings.purchase.paywallNoUpload")
                if entry == .cloudStorage {
                    ModalDescription(key: "settings.purchase.paywallCloudNext")
                } else if entry == .clipLimit {
                    ModalDescription(key: "settings.purchase.paywallLimitNext")
                }
                legalLinks
            }
        }
        .task {
            await purchase.refreshEntitlements()
            await purchase.loadProduct()
        }
        .interactiveDismissDisabled(purchase.busy)
    }

    private var comparison: some View {
        VStack(spacing: 0) {
            HStack(spacing: LayoutMetrics.small) {
                Spacer(minLength: 0)
                planHeader("settings.purchase.planFree", active: store.purchaseAccess == .free)
                planHeader("settings.purchase.planPro", active: store.purchaseAccess == .pro)
            }
            .padding(.bottom, LayoutMetrics.small)
            Divider()
            feature("settings.purchase.planCapacity", free: "settings.purchase.planLimit", pro: "settings.purchase.planUnlimited")
            Divider()
            feature("settings.purchase.planCapture", included: true)
            Divider()
            feature("settings.purchase.planTags", free: "settings.purchase.planTagLimit", pro: "settings.purchase.planUnlimited")
            Divider()
            feature("settings.purchase.planMarkers", included: false)
            Divider()
            feature("settings.purchase.planCloud", included: false)
            Divider()
            feature("settings.purchase.planTagSync", included: false)
        }
        .padding(LayoutMetrics.medium)
        .background(theme.panelSurface,in:RoundedRectangle(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(theme.divider,lineWidth: 1) }
    }

    private func planHeader(_ key: String, active: Bool) -> some View {
        VStack(spacing: LayoutMetrics.xSmall) {
            if key == "settings.purchase.planPro" {
                ClipProBadge()
            } else {
                Text(verbatim: language.localized(key)).font(.headline)
            }
            if active {
                Text(verbatim: language.localized("settings.purchase.planCurrent"))
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        .frame(width: planWidth)
    }

    private func feature(_ key: String, free: String, pro: String) -> some View {
        HStack(spacing: LayoutMetrics.small) {
            Text(verbatim: language.localized(key)).font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(verbatim: language.localized(free)).font(.callout)
                .frame(width: planWidth)
            Text(verbatim: language.localized(pro)).font(.callout.weight(.medium))
                .foregroundStyle(theme.action).frame(width: planWidth)
        }
        .multilineTextAlignment(.center)
        .padding(.vertical, LayoutMetrics.small)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func feature(_ key: String, included: Bool) -> some View {
        HStack(spacing: LayoutMetrics.small) {
            Text(verbatim: language.localized(key)).font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading)
            availability(included).frame(width: planWidth)
            availability(true).frame(width: planWidth)
        }
        .padding(.vertical, LayoutMetrics.small)
        .fixedSize(horizontal: false,vertical: true)
    }

    private func availability(_ included: Bool) -> some View {
        Image(systemName: included ? "checkmark" : "minus")
            .font(.system(size: 14,weight: .medium))
            .foregroundStyle(included ? theme.action : .secondary)
            .accessibilityLabel(Text(verbatim: language.localized(included ? "settings.purchase.planIncluded" : "settings.purchase.planNotIncluded")))
    }

    private var actions: some View {
        VStack(spacing: LayoutMetrics.medium) {
            Text(verbatim: language.localized("settings.purchase.planLifetime"))
                .font(.caption).foregroundStyle(.secondary)
            if store.purchaseAccess == .pro {
                Text(verbatim: language.localized("settings.purchase.pro"))
                    .font(.callout.weight(.semibold)).padding(8).clipProSurface()
                Button(language.localized("common.done")) { dismiss() }
                    .buttonStyle(.borderedProminent)
            } else if !purchase.configured {
                ModalDescription(key: "settings.purchase.productUnavailable")
                Text(verbatim: language.localized("settings.purchase.upgrade"))
                    .font(.headline)
                    .frame(maxWidth: .infinity).padding(LayoutMetrics.medium)
                    .clipProSurface().opacity(0.5)
                    .accessibilityAddTraits(.isStaticText)
            } else if let product = purchase.product {
                Button { Task { await purchase.purchase() } } label: {
                    HStack {
                        Text(verbatim: language.localized("settings.purchase.upgrade"))
                        Spacer()
                        Text(verbatim: product.displayPrice)
                    }.frame(maxWidth: .infinity)
                }
                .buttonStyle(ClipProButtonStyle())
                .disabled(purchase.busy)
                .accessibilityIdentifier("clip-pro-purchase")
            } else if purchase.loadingProduct {
                ProgressView()
            } else {
                ModalDescription(key: "settings.purchase.productUnavailable")
                Button(language.localized("settings.purchase.retry")) { Task { await purchase.loadProduct() } }
                    .buttonStyle(.bordered)
                    .disabled(purchase.busy)
            }
            if purchase.configured {
                Button(language.localized("settings.purchase.restore")) { Task { await purchase.restore() } }
                    .disabled(purchase.busy)
                    .accessibilityIdentifier("clip-pro-restore")
            }
            if purchase.busy { ProgressView().controlSize(.small) }
            if let notice = purchase.notice { ModalDescription(key: notice) }
        }
        .frame(maxWidth: .infinity)
    }

    private var legalLinks: some View {
        let code = language.resolvedLanguage()
        let site = "https://clip.ioant.com/" + (["zh-Hans","zh-Hant","ja","ko"].contains(code) ? code + "/" : "")
        return HStack(spacing: LayoutMetrics.large) {
            if let url = URL(string: site + "privacy.html") {
                Link(destination: url) { Text(verbatim: language.localized("settings.about.privacy")) }
            }
            if let url = URL(string: site + "terms.html") {
                Link(destination: url) { Text(verbatim: language.localized("settings.about.terms")) }
            }
        }
        .font(.caption)
        .frame(maxWidth: .infinity)
    }
}

// Pro identity is independent of the user's ordinary theme accent, with
// opaque high-contrast colors that remain legible in light and dark mode.
enum ClipProPalette {
    static let ink = Color(red: 1, green: 0.92, blue: 0.72)
    static let mutedInk = Color(red: 0.96, green: 0.91, blue: 1)
    static let edge = Color(red: 0.83, green: 0.68, blue: 0.38)
    static let background = LinearGradient(
        colors: [Color(red: 0.23, green: 0.12, blue: 0.40),
                 Color(red: 0.37, green: 0.22, blue: 0.56)],
        startPoint: .topLeading, endPoint: .bottomTrailing)
}

extension View {
    func clipProSurface(radius: CGFloat = 10) -> some View {
        foregroundStyle(ClipProPalette.ink)
            .background(ClipProPalette.background, in: RoundedRectangle(cornerRadius: radius))
            .overlay { RoundedRectangle(cornerRadius: radius).strokeBorder(ClipProPalette.edge.opacity(0.8), lineWidth: 1).allowsHitTesting(false) }
    }
}

struct ClipProBadge: View {
    var body: some View {
        Text(verbatim: "💎 PRO")
            .font(.caption2.weight(.semibold))
            .fixedSize()
            .padding(.horizontal, 8).padding(.vertical, 4)
            .clipProSurface(radius: 9)
    }
}

struct ClipProButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.semibold))
            .padding(.horizontal, LayoutMetrics.medium)
            .padding(.vertical, LayoutMetrics.small)
            .frame(minHeight: ClipControlMetrics.actionTarget)
            .clipProSurface()
            .opacity(enabled ? (configuration.isPressed ? 0.82 : 1) : 0.48)
            .contentShape(Rectangle())
    }
}
