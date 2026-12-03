#if os(iOS)
import SwiftUI
import Foundation
#if DEBUG && targetEnvironment(simulator)
import os
#endif

/// A small read-only native projection of the shared HTML guide. Generated
/// from all five website pages and verified against them before each build.
private struct NativeGuideDocument: Decodable {
    struct Mode: Decodable, Identifiable {
        let id: String
        let title: String
        let description: String
        var symbol: String {
            switch id {
            case "page": "doc.text"
            case "viewport": "viewfinder"
            default: "text.viewfinder"
            }
        }
    }
    struct Section: Decodable, Identifiable {
        let platform: String
        let id: String
        let title: String
        let description: String
        let steps: [String]
        let modes: [Mode]
        let note: String
        var symbol: String {
            switch id {
            case "start": "doc.on.clipboard"
            case "mobileSafari": "safari"
            case "mobileShare": "square.and.arrow.up"
            case "captureModes": "rectangle.on.rectangle"
            case "cloud": "icloud"
            case "privacy": "checkmark.shield"
            default: "lightbulb"
            }
        }
    }
    let title: String
    let intro: String
    let sections: [Section]
    static let bundled: [String:NativeGuideDocument] = {
        guard let url = Bundle.main.resourceURL?.appendingPathComponent("guide/native-content.json"),
              let data = try? Data(contentsOf: url),
              let documents = try? JSONDecoder().decode([String:NativeGuideDocument].self,from:data) else { return [:] }
        return documents
    }()
}

struct UsageGuideNativePage: View {
    @Environment(\.clipTheme) private var theme
    let code: String
    let onViewed: () -> Void

    var body: some View {
        Group {
            if let document = NativeGuideDocument.bundled[code] {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        VStack(alignment: .leading, spacing: 12) {
                            Image("ClipBrandLogo").renderingMode(.original)
                                .resizable().scaledToFit()
                                .frame(width: 52,height: 52)
                                .clipShape(RoundedRectangle(cornerRadius:12))
                                .accessibilityHidden(true)
                            Text(verbatim: document.title)
                                .font(.title.weight(.semibold)).accessibilityAddTraits(.isHeader)
                            description(document.intro)
                        }
                        .padding(.top,8).padding(.bottom,24)

                        ForEach(document.sections.filter { $0.platform != "mac" }) { section in
                            ClipThemeDivider()
                            sectionView(section).padding(.vertical,22)
                        }
                        ClipThemeDivider()
                        Text(verbatim: "ioant-Clip")
                            .font(.caption).foregroundStyle(.secondary)
                            .padding(.top,17)
                    }
                    .frame(maxWidth:820, alignment:.leading)
                    .padding(.horizontal,20).padding(.vertical,16)
                    .frame(maxWidth:.infinity, alignment:.center)
                }
                .scrollBounceBehavior(.basedOnSize)
                .onAppear(perform:onViewed)
            } else {
                ContentUnavailableView("reader.preview.error",systemImage:"lightbulb")
            }
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity)
        .background(theme.readerSurface.ignoresSafeArea())
    }

    private func description(_ text: String) -> some View {
        Text(verbatim:text)
            .font(.callout).foregroundStyle(.secondary)
            .fixedSize(horizontal:false,vertical:true)
            .frame(maxWidth:.infinity,alignment:.leading)
    }

    private func heading(_ title: String, symbol: String, font: Font) -> some View {
        Label {
            Text(verbatim:title).font(font).foregroundStyle(.primary)
                .fixedSize(horizontal:false,vertical:true)
        } icon: {
            Image(systemName:symbol).font(.system(size:19,weight:.regular))
                .foregroundStyle(theme.action).frame(width:24)
                .accessibilityHidden(true)
        }
        .accessibilityAddTraits(.isHeader)
    }

    private func sectionView(_ section: NativeGuideDocument.Section) -> some View {
        VStack(alignment:.leading,spacing:12) {
            heading(section.title,symbol:section.symbol,font:.headline)
            description(section.description)
            ForEach(section.modes) { mode in
                VStack(alignment:.leading,spacing:8) {
                    heading(mode.title,symbol:mode.symbol,font:.subheadline.weight(.medium))
                    description(mode.description)
                }
                .padding(13).frame(maxWidth:.infinity,alignment:.leading)
                .background(theme.panelSurface,in:RoundedRectangle(cornerRadius:9))
                .overlay { RoundedRectangle(cornerRadius:9).strokeBorder(theme.divider,lineWidth:1) }
            }
            if !section.steps.isEmpty {
                VStack(spacing:8) {
                    ForEach(Array(section.steps.enumerated()),id:\.offset) { index, step in
                        HStack(alignment:.center,spacing:12) {
                            Text(verbatim:String(index+1)).font(.caption.weight(.semibold))
                                .foregroundStyle(theme.action)
                                .frame(width:25,height:25)
                                .background(theme.selectedFilter,in:Circle())
                            Text(verbatim:step).font(.callout)
                                .fixedSize(horizontal:false,vertical:true)
                                .frame(maxWidth:.infinity,alignment:.leading)
                        }
                        .padding(.horizontal,13).padding(.vertical,9)
                        .frame(minHeight:42)
                        .background(theme.panelSurface,in:RoundedRectangle(cornerRadius:8))
                        .overlay { RoundedRectangle(cornerRadius:8).strokeBorder(theme.divider,lineWidth:1) }
                    }
                }
                .padding(.top,4)
            }
            if !section.note.isEmpty { description(section.note) }
        }
        .frame(maxWidth:.infinity,alignment:.leading)
    }
}

#if DEBUG && targetEnvironment(simulator)
/// Measures time from the presentation request to native content appearance.
@MainActor enum GuidePresentationProbe {
    static var enabled: Bool { ProcessInfo.processInfo.arguments.contains("--clip-guide-presentation-probe") }
    private static var start: TimeInterval?
    static var started: Bool { start != nil }
    static func begin() { start = ProcessInfo.processInfo.systemUptime }
    static func appeared() {
        guard let start else { return }
        let elapsed = (ProcessInfo.processInfo.systemUptime - start)*1000
        Logger(subsystem:"com.ioant.clip.guide",category:"presentation").notice("CLIP_GUIDE_APPEARED_MS=\(elapsed,privacy:.public)")
    }
}
#endif
#endif
