import AppKit
import UniformTypeIdentifiers
import ImageIO

/// Explicit Save only. The main app is the sole library writer.
@MainActor final class MacShareViewController: NSViewController {
    private lazy var language = CaptureLanguage.read(from:CaptureLanguage.groupFile)
        ?? CaptureLanguage.resolve(selection:"system",preferred:Locale.preferredLanguages)
    private func localized(_ key:String) -> String { CaptureLanguage.localized(key,language:language) }
    private let status = NSTextField(wrappingLabelWithString:"")
    private lazy var save = NSButton(title:localized("common.save"),target:self,action:#selector(saveCapture))
    private lazy var cancel = NSButton(title:localized("common.cancel"),target:self,action:#selector(cancelCapture))
    private var working = false

    override func loadView() {
        view = NSView(frame:NSRect(x:0,y:0,width:400,height:280))
        let logo = NSImageView()
        logo.image = NSImage(named:"ClipBrandLogo")
        logo.imageScaling = .scaleProportionallyUpOrDown
        logo.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([logo.widthAnchor.constraint(equalToConstant:52),logo.heightAnchor.constraint(equalToConstant:52)])
        let title = NSTextField(labelWithString:"ioant Clip")
        title.font = .systemFont(ofSize:18,weight:.medium)
        let header = NSStackView(views:[logo,title])
        header.orientation = .horizontal
        header.spacing = 12
        let intro = NSTextField(wrappingLabelWithString:localized("settings.brand.description"))
        let info = NSTextField(wrappingLabelWithString:localized("share.macSupportedItems"))
        intro.textColor = .secondaryLabelColor
        info.textColor = .secondaryLabelColor
        status.textColor = .secondaryLabelColor
        status.isHidden = true
        save.bezelStyle = .rounded
        save.keyEquivalent = "\r"
        cancel.bezelStyle = .rounded
        cancel.keyEquivalent = "\u{1b}"
        let actions = NSStackView(views:[cancel,save])
        actions.orientation = .horizontal
        actions.spacing = 8
        let stack = NSStackView(views:[header,intro,info,status,actions])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo:view.leadingAnchor,constant:20),
            stack.trailingAnchor.constraint(equalTo:view.trailingAnchor,constant:-20),
            stack.topAnchor.constraint(equalTo:view.topAnchor,constant:20),
            stack.bottomAnchor.constraint(lessThanOrEqualTo:view.bottomAnchor,constant:-20),
            intro.widthAnchor.constraint(lessThanOrEqualTo:stack.widthAnchor),
            info.widthAnchor.constraint(lessThanOrEqualTo:stack.widthAnchor),
            status.widthAnchor.constraint(lessThanOrEqualTo:stack.widthAnchor)
        ])
        preferredContentSize = NSSize(width:400,height:280)
    }

    @objc private func cancelCapture() {
        guard !working else { return }
        extensionContext?.completeRequest(returningItems:[],completionHandler:nil)
    }

    @objc private func saveCapture() {
        guard !working else { return }
        working = true
        save.isEnabled = false
        cancel.isEnabled = false
        status.stringValue = localized("share.saving")
        status.isHidden = false
        Task { @MainActor in
            do {
                let items = (extensionContext?.inputItems as? [NSExtensionItem]) ?? []
                let providers = items.flatMap { $0.attachments ?? [] }
                guard providers.count <= ShareCaptureComposer.maxProviders else { throw WebCapture.ImportError.unsupported }
                let data = try await envelope(items:items,providers:providers)
                _ = try SharedCaptureInbox.enqueue(data)
                try? SharedExtensionEvidence.record(.share,activity:.queued)
                extensionContext?.completeRequest(returningItems:[],completionHandler:nil)
            } catch {
                switch error {
                case WebCapture.ImportError.tooLarge: status.stringValue = localized("error.capture.large")
                case WebCapture.ImportError.unsupported: status.stringValue = localized("error.capture.format")
                case WebCapture.ImportError.empty: status.stringValue = localized("error.capture.empty")
                default: status.stringValue = localized("share.error")
                }
                working = false
                save.isEnabled = true
                cancel.isEnabled = true
            }
        }
    }

    private func envelope(items:[NSExtensionItem],providers:[NSItemProvider]) async throws -> Data {
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.propertyList.identifier) {
            if let payload = try await provider.loadItem(forTypeIdentifier:UTType.propertyList.identifier) as? [String:Any],
               let results = payload[NSExtensionJavaScriptPreprocessingResultsKey] as? [String:Any] {
                return try ShareCaptureComposer.webPageEnvelope(results)
            }
        }
        var composer = ShareCaptureComposer()
        for item in items { if let text = item.attributedContentText?.string { try composer.addText(text) } }
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                let value = try await provider.loadItem(forTypeIdentifier:UTType.image.identifier)
                try composer.addPNG(Self.png(value))
            } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                let value = try await provider.loadItem(forTypeIdentifier:UTType.url.identifier)
                guard let url = (value as? URL) ?? (value as? String).flatMap(URL.init(string:)) else { throw WebCapture.ImportError.unsupported }
                try composer.addURL(url)
            } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                let value = try await provider.loadItem(forTypeIdentifier:UTType.plainText.identifier)
                guard let text = (value as? String) ?? (value as? NSAttributedString)?.string else { throw WebCapture.ImportError.unsupported }
                try composer.addText(text)
            } else { throw WebCapture.ImportError.unsupported }
        }
        // URL-only sharing saves the URL, not a falsely claimed full capture.
        return try composer.envelope()
    }

    private static func png(_ item: Any?) throws -> Data {
        let image: CGImage?
        if let nsImage = item as? NSImage {
            image = nsImage.cgImage(forProposedRect:nil,context:nil,hints:nil)
        } else {
            let data: Data
            if let value = item as? Data { data = value }
            else if let url = item as? URL, url.isFileURL {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let info = try url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey])
                guard info.isRegularFile == true, let size = info.fileSize,size <= WebCapture.maxBytes else { throw WebCapture.ImportError.tooLarge }
                data = try Data(contentsOf:url)
            } else { throw WebCapture.ImportError.unsupported }
            guard data.count <= WebCapture.maxBytes,
                  let source = CGImageSourceCreateWithData(data as CFData,nil),
                  let props = CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any],
                  let width = props[kCGImagePropertyPixelWidth] as? NSNumber,
                  let height = props[kCGImagePropertyPixelHeight] as? NSNumber,
                  width.doubleValue * height.doubleValue <= 24_000_000 else { throw WebCapture.ImportError.tooLarge }
            image = CGImageSourceCreateImageAtIndex(source,0,nil)
        }
        guard let image, Double(image.width)*Double(image.height)<=24_000_000,
              let data = NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:]) else { throw WebCapture.ImportError.tooLarge }
        return data
    }
}
