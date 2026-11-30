import SwiftUI

/// Native lightweight symbol animation only for an actual executing clip.
/// No timers or animation in inactive list rows.
struct CloudActivityIcon: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.clipTheme) private var theme
    @EnvironmentObject private var language: LanguagePreferences
    let stage: ClipCloudActivityStage
    var body: some View {
        Image(systemName:stage.symbol)
            .font(.caption.weight(.medium))
            .foregroundStyle(theme.action)
            .symbolEffect(.pulse,options:.repeating,isActive:!reduceMotion)
            .accessibilityLabel(Text(verbatim:language.localized(stage.label)))
            #if os(macOS)
            .help(Text(verbatim:language.localized(stage.label)))
            #endif
    }
}

struct CloudActivityLabel: View {
    @EnvironmentObject private var language: LanguagePreferences
    let activity: LocalLibraryStore.CloudActivity
    var body: some View {
        HStack(spacing: 6) {
            CloudActivityIcon(stage:activity.stage)
            Text(verbatim:language.localized(activity.stage.label))
            if let (done,total) = activity.stage.counts {
                Text(verbatim:"\(done)/\(total)").monospacedDigit()
            }
            Spacer(minLength:0)
            TimelineView(.periodic(from:activity.started,by:1)) { context in
                let seconds = max(0,Int(context.date.timeIntervalSince(activity.started)))
                Text(verbatim:String(format:"%d:%02d",seconds/60,seconds%60))
                    .monospacedDigit().foregroundStyle(.secondary)
            }
        }
        .font(.caption)
        .accessibilityElement(children:.combine)
    }
}
