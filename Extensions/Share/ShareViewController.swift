import UIKit
import UniformTypeIdentifiers
import WebKit

/// A deliberate Save tap is required. Safari supplies its page capture
/// through the same share item channel as other source attachments.
final class ShareViewController: UIViewController {
    private let status = UILabel()
    private let save = UIButton(type: .system)
    private let cancel = UIButton(type: .system)
    private let brandColor = UIColor(red: 0.39, green: 0.29, blue: 0.65, alpha: 1)
    private var working = false
    private var fallbackEnvelope: Data?
    private var pageLoader: ShareURLPageLoader?
    private lazy var language = CaptureLanguage.read(from: CaptureLanguage.groupFile)
        ?? CaptureLanguage.resolve(selection: "system", preferred: Locale.preferredLanguages)
    private func localized(_ key: String) -> String {
        CaptureLanguage.localized(key, language: language)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        view.tintColor = brandColor

        let logo = UIImageView(image: UIImage(named: "ClipBrandLogo"))
        logo.contentMode = .scaleAspectFit
        logo.layer.cornerRadius = 15
        logo.clipsToBounds = true
        logo.isAccessibilityElement = false
        NSLayoutConstraint.activate([
            logo.widthAnchor.constraint(equalToConstant: 60),
            logo.heightAnchor.constraint(equalToConstant: 60)
        ])
        let brand = makeLabel("ioant Clip", style: .title2, color: .label, centered: true)
        brand.font = .preferredFont(forTextStyle: .title2)
        brand.accessibilityTraits.insert(.header)
        let introduction = makeLabel(localized("settings.brand.description"), style: .subheadline, color: .secondaryLabel, centered: true)

        let capabilities = UIStackView(arrangedSubviews: [
            makeLabel(localized("share.supportedTitle"), style: .headline, color: .label),
            capability("doc.text", key: "share.supportedPage"),
            capability("link", key: "share.supportedLink"),
            capability("photo.on.rectangle", key: "share.supportedItems")
        ])
        capabilities.axis = .vertical
        capabilities.spacing = 10
        capabilities.isLayoutMarginsRelativeArrangement = true
        capabilities.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 14, leading: 14, bottom: 14, trailing: 14)
        capabilities.backgroundColor = .secondarySystemBackground
        capabilities.layer.cornerRadius = 14

        status.font = .preferredFont(forTextStyle: .footnote)
        status.adjustsFontForContentSizeCategory = true
        status.numberOfLines = 0
        status.textColor = .secondaryLabel
        status.textAlignment = .center
        status.isHidden = true
        status.accessibilityIdentifier = "clipShareStatus"

        var primary = UIButton.Configuration.filled()
        primary.title = localized("common.save")
        primary.baseBackgroundColor = brandColor
        primary.baseForegroundColor = .white
        primary.cornerStyle = .large
        primary.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)
        save.configuration = primary
        save.titleLabel?.adjustsFontForContentSizeCategory = true
        save.accessibilityIdentifier = "clipShareSave"
        save.addTarget(self, action: #selector(saveCapture), for: .touchUpInside)
        save.heightAnchor.constraint(greaterThanOrEqualToConstant: 48).isActive = true

        var secondary = UIButton.Configuration.plain()
        secondary.title = localized("common.cancel")
        secondary.baseForegroundColor = .secondaryLabel
        cancel.configuration = secondary
        cancel.accessibilityIdentifier = "clipShareCancel"
        cancel.addTarget(self, action: #selector(cancelCapture), for: .touchUpInside)
        cancel.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true

        let header = UIStackView(arrangedSubviews: [logo, brand, introduction])
        header.axis = .vertical
        header.alignment = .center
        header.spacing = 8

        let stack = UIStackView(arrangedSubviews: [header, capabilities, status, save, cancel])
        stack.axis = .vertical
        stack.spacing = 12
        stack.setCustomSpacing(18, after: header)
        stack.setCustomSpacing(16, after: capabilities)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let scroll = UIScrollView()
        scroll.alwaysBounceVertical = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 20),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -16),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -40)
        ])
        preferredContentSize = CGSize(width: 380, height: 480)
    }

    private func makeLabel(_ text: String, style: UIFont.TextStyle, color: UIColor, centered: Bool = false) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = .preferredFont(forTextStyle: style)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = color
        label.numberOfLines = 0
        label.textAlignment = centered ? .center : .natural
        return label
    }

    private func capability(_ symbol: String, key: String) -> UIView {
        let icon = UIImageView(image: UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .regular)))
        icon.tintColor = brandColor
        icon.contentMode = .scaleAspectFit
        icon.widthAnchor.constraint(equalToConstant: 24).isActive = true
        icon.isAccessibilityElement = false
        let row = UIStackView(arrangedSubviews: [icon, makeLabel(localized(key), style: .subheadline, color: .secondaryLabel)])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 10
        return row
    }

    private func showStatus(_ key: String) {
        status.text = localized(key)
        status.isHidden = false
    }

    @objc private func cancelCapture() {
        guard !working else { return }
        extensionContext?.completeRequest(returningItems: [], completionHandler: nil)
    }
    @objc private func saveCapture() {
        guard !working else { return }
        working = true
        save.isEnabled = false
        cancel.isEnabled = false
        showStatus("share.saving")
        Task { @MainActor in
            do {
                let items = (extensionContext?.inputItems as? [NSExtensionItem]) ?? []
                let providers = items.flatMap { $0.attachments ?? [] }
                guard providers.count <= ShareCaptureComposer.maxProviders else { throw WebCapture.ImportError.unsupported }
                let envelope: Data
                if let fallbackEnvelope {
                    envelope = fallbackEnvelope
                } else {
                    envelope = try await captureEnvelope(items: items, providers: providers)
                }
                _ = try SharedCaptureInbox.enqueue(envelope)
                try? SharedExtensionEvidence.record(.share, activity: .queued)
                extensionContext?.completeRequest(returningItems: [], completionHandler: nil)
            } catch {
                if fallbackEnvelope != nil {
                    showStatus("share.pageUnavailable")
                    save.configuration?.title = localized("share.saveLinkOnly")
                } else {
                    switch error {
                case WebCapture.ImportError.tooLarge: showStatus("error.capture.large")
                case WebCapture.ImportError.unsupported: showStatus("error.capture.format")
                case WebCapture.ImportError.empty: showStatus("error.capture.empty")
                default: showStatus("share.error")
                    }
                }
                working = false
                save.isEnabled = true
                cancel.isEnabled = true
            }
        }
    }

    private func captureEnvelope(items: [NSExtensionItem], providers: [NSItemProvider]) async throws -> Data {
        let propertyList = UTType.propertyList.identifier
        for provider in providers where provider.hasItemConformingToTypeIdentifier(propertyList) {
            let item = try await provider.loadItem(forTypeIdentifier: propertyList)
            guard let payload = item as? [String: Any],
                  let results = payload[NSExtensionJavaScriptPreprocessingResultsKey] as? [String: Any] else { continue }
            return try ShareCaptureComposer.webPageEnvelope(results)
        }

        var composer = ShareCaptureComposer()
        for item in items {
            if let text = item.attributedContentText?.string { try composer.addText(text) }
        }
        for provider in providers {
            // A file URL offered by an image provider is not a web link.
            if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                let value = try await provider.loadItem(forTypeIdentifier: UTType.image.identifier)
                let image: UIImage?
                if let value = value as? UIImage { image = value }
                else if let data = value as? Data, data.count <= WebCapture.maxBytes { image = UIImage(data: data) }
                else if let file = value as? URL, file.isFileURL,
                        let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                        size <= WebCapture.maxBytes { image = UIImage(contentsOfFile: file.path) }
                else { image = nil }
                guard let image, image.size.width * image.size.height * image.scale * image.scale <= 24_000_000,
                      let data = image.pngData() else { throw WebCapture.ImportError.tooLarge }
                try composer.addPNG(data)
            } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                let value = try await provider.loadItem(forTypeIdentifier: UTType.url.identifier)
                guard let link = (value as? URL) ?? (value as? String).flatMap(URL.init(string:)) else {
                    throw WebCapture.ImportError.unsupported
                }
                try composer.addURL(link)
            } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                let value = try await provider.loadItem(forTypeIdentifier: UTType.plainText.identifier)
                guard let text = (value as? String) ?? (value as? NSAttributedString)?.string else { throw WebCapture.ImportError.unsupported }
                try composer.addText(text)
            } else { throw WebCapture.ImportError.unsupported }
        }
        let fallback = try composer.envelope()
        guard let url = composer.pageCandidate else { return fallback }
        // Chrome/other browsers usually give us only a URL. Reload in a
        // temporary local WebKit context, not the source browser's session.
        showStatus("share.loadingPage")
        // The extension's card is not the source browser viewport. Use the
        // active scene/display geometry for a URL-only reload; Safari's live
        // page preprocessing above still preserves its actual DOM viewport.
        let scene = view.window?.windowScene
        let display = scene?.screen.bounds.size ?? view.bounds.size
        let sceneSize = scene?.coordinateSpace.bounds.size ?? display
        let viewport = CGSize(width: max(sceneSize.width, display.width),
                              height: max(sceneSize.height, display.height))
        let loader = ShareURLPageLoader(viewport: viewport, prefersDesktop: traitCollection.userInterfaceIdiom == .pad)
        pageLoader = loader
        defer { pageLoader = nil }
        do {
            return try await loader.capture(url)
        } catch {
            // Do not claim that a link is a full webpage. Require another
            // explicit Save tap to retain the link if retrieval fails.
            fallbackEnvelope = fallback
            throw error
        }
    }
}
