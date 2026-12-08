import SwiftUI

// Type scale — Hermes Portal design language (Canary).
//
// Display headings & wordmarks use Oswald (OFL); UI and body copy use Mona Sans (OFL)
// shifted slightly up in weight for crispness on dark navy surfaces; metadata, tags,
// section captions, paths, and code use monospaced. Every style scales with Dynamic Type.

nonisolated extension Font {
    /// Brand wordmark and hero H1 (Oswald Light/Regular, `-1px` tracking).
    static let hermesDisplayXL = Font.custom("Oswald-Regular_Light", size: 36, relativeTo: .largeTitle)
    /// Screen-level statements and panel titles (Oswald Light/Regular).
    static let hermesLargeTitle = Font.custom("Oswald-Regular_Light", size: 30, relativeTo: .largeTitle)
    /// A screen's main heading or sub-page H2 (Oswald Regular).
    static let hermesTitle = Font.custom("Oswald-Regular", size: 24, relativeTo: .title2)
    /// A heading inside a screen (Oswald Regular).
    static let hermesTitle3 = Font.custom("Oswald-Regular", size: 20, relativeTo: .title3)
    /// Row titles and anything that names a thing (Mona Sans SemiBold).
    static let hermesHeadline = Font.custom("MonaSans-ExtraLight_SemiBold", size: 15, relativeTo: .headline)
    /// Running text, chat messages (Mona Sans Regular/Medium).
    static let hermesBody = Font.custom("MonaSans-ExtraLight_Regular", size: 15, relativeTo: .body)
    /// Slightly smaller running text: descriptions under a heading.
    static let hermesCallout = Font.custom("MonaSans-ExtraLight_Regular", size: 14, relativeTo: .callout)
    /// Row subtitles and previews.
    static let hermesSubheadline = Font.custom("MonaSans-ExtraLight_Regular", size: 13.5, relativeTo: .subheadline)
    /// Metadata lines.
    static let hermesFootnote = Font.custom("MonaSans-ExtraLight_Medium", size: 12.5, relativeTo: .footnote)
    /// Timestamps and supporting text.
    static let hermesCaption = Font.custom("MonaSans-ExtraLight_Medium", size: 11.5, relativeTo: .caption)
    /// Section captions and uppercase chips: monospaced, quiet, tracked (`--portal-sidebar-caption`).
    static let hermesLabel = Font.system(.caption, design: .monospaced, weight: .medium)
    /// Compact mono micro-tags (status pills, ages, `// NOUS RESEARCH`).
    static let hermesMonoMicro = Font.system(.caption2, design: .monospaced, weight: .medium)
    /// Code, commands, identifiers at reading size.
    static let hermesMono = Font.system(.callout, design: .monospaced)
    /// Tool output, logs, long values, agent subtitles.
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
