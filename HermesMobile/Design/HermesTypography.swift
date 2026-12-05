import SwiftUI

// Type scale.
//
// Every style is a system text style, so it follows the user's Dynamic Type
// setting. Prose is SF; anything Hermes produced as code, a command or tool
// output is SF Mono.

nonisolated extension Font {
    /// Screen-level statements: the welcome title, a big number.
    static let hermesLargeTitle = Font.system(.largeTitle, weight: .bold)
    /// A screen's main heading when the navigation bar doesn't carry it.
    static let hermesTitle = Font.system(.title2, weight: .semibold)
    /// A heading inside a screen.
    static let hermesTitle3 = Font.system(.title3, weight: .semibold)
    /// Row titles and anything that names a thing.
    static let hermesHeadline = Font.system(.headline)
    /// Running text, chat messages.
    static let hermesBody = Font.system(.body)
    /// Slightly smaller running text: descriptions under a heading.
    static let hermesCallout = Font.system(.callout)
    /// Row subtitles and previews.
    static let hermesSubheadline = Font.system(.subheadline)
    /// Metadata lines.
    static let hermesFootnote = Font.system(.footnote)
    /// Timestamps and the smallest supporting text.
    static let hermesCaption = Font.system(.caption)
    /// Section labels and badges: small, semibold.
    static let hermesLabel = Font.system(.caption, weight: .semibold)
    /// Code, commands, identifiers at reading size.
    static let hermesMono = Font.system(.callout, design: .monospaced)
    /// Tool output, logs, long values.
    static let hermesMonoSmall = Font.system(.footnote, design: .monospaced)
}

#Preview("Type scale") {
    ScrollView {
        VStack(alignment: .leading, spacing: Spacing.md) {
            Text("hermesLargeTitle").font(.hermesLargeTitle)
            Text("hermesTitle").font(.hermesTitle)
            Text("hermesTitle3").font(.hermesTitle3)
            Text("hermesHeadline").font(.hermesHeadline)
            Text("hermesBody: the quick brown fox").font(.hermesBody)
            Text("hermesCallout: the quick brown fox").font(.hermesCallout)
            Text("hermesSubheadline: the quick brown fox").font(.hermesSubheadline)
            Text("hermesFootnote: the quick brown fox").font(.hermesFootnote)
            Text("hermesCaption: the quick brown fox").font(.hermesCaption)
            Text("HERMESLABEL").font(.hermesLabel)
            Text("hermesMono: hermes-mobile pair").font(.hermesMono)
            Text("hermesMonoSmall: GET /api/health 200").font(.hermesMonoSmall)
        }
        .foregroundStyle(.hermesInk)
        .padding(Spacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    .background(.hermesBackground)
}
