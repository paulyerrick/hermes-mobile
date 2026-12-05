import HermesKit
import ImageIO
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Getting things ready to send

/// Turns photos, files and drops into attachments Hermes accepts: pictures as PNG,
/// JPEG, GIF, WebP or BMP no larger than they need to be, anything else as a file.
nonisolated enum ChatAttachmentPrep {
    enum Failure: LocalizedError {
        case tooLarge(String)
        case unreadable(String)
        case folder(String)
        case nothingToAttach

        var errorDescription: String? {
            switch self {
            case .tooLarge(let name):
                "\(name) is larger than \(OutgoingAttachment.maxBytes / (1024 * 1024)) MB, the most Hermes takes."
            case .unreadable(let name):
                "\(name) could not be read."
            case .folder(let name):
                "\(name) is a folder. Send the files in it instead."
            case .nothingToAttach:
                "There was nothing in it that can be sent."
            }
        }
    }

    /// The longest side a picture is sent at. Vision models scale down further anyway.
    static let maxPixelSize = 3072
    /// A picture already in a format Hermes takes is sent untouched below this size.
    static let keepOriginalBelow = 8 * 1024 * 1024
    /// Pictures can be shrunk, so a larger original is still worth reading.
    static let largestImageToRead = 200 * 1024 * 1024

    /// A picture, from whatever format it came in.
    @concurrent static func image(_ data: Data, suggestedName: String?) async throws -> OutgoingAttachment {
        let label = suggestedName ?? "The picture"
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 else {
            throw Failure.unreadable(label)
        }
        let type = (CGImageSourceGetType(source) as String?).flatMap { UTType($0) }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        let width = properties[kCGImagePropertyPixelWidth] as? Int ?? 0
        let height = properties[kCGImagePropertyPixelHeight] as? Int ?? 0
        let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
        let preview = thumbnail(source, maxPixelSize: 360).flatMap { jpeg($0, quality: 0.7) }

        let keptExtension = type.flatMap(sendableExtension)
        let isGIF = type?.conforms(to: .gif) == true
        let fitsAsIs = data.count <= keepOriginalBelow && max(width, height) <= maxPixelSize && orientation == 1
        if let keptExtension, let type, isGIF ? data.count <= OutgoingAttachment.maxBytes : fitsAsIs {
            return OutgoingAttachment(
                kind: .image, name: fileName(suggestedName, fallback: "Picture", extension: keptExtension),
                mimeType: type.preferredMIMEType ?? "image/\(keptExtension)", data: data, preview: preview)
        }

        // HEIC, oversized or turned on its side: redraw upright as a JPEG, without the photo's metadata.
        guard let image = thumbnail(source, maxPixelSize: min(maxPixelSize, max(width, height, 1))),
              let encoded = jpeg(image, quality: 0.85)
        else { throw Failure.unreadable(label) }
        guard encoded.count <= OutgoingAttachment.maxBytes else { throw Failure.tooLarge(label) }
        return OutgoingAttachment(
            kind: .image, name: fileName(suggestedName, fallback: "Picture", extension: "jpg"), mimeType: "image/jpeg",
            data: encoded, preview: preview)
    }

    /// Any other file, sent as it is.
    static func file(_ data: Data, suggestedName: String?, type: UTType?) throws -> OutgoingAttachment {
        let name = fileName(suggestedName, fallback: "File", extension: type?.preferredFilenameExtension)
        guard !data.isEmpty else { throw Failure.unreadable(name) }
        guard data.count <= OutgoingAttachment.maxBytes else { throw Failure.tooLarge(name) }
        return OutgoingAttachment(
            kind: .file, name: name, mimeType: type?.preferredMIMEType ?? "application/octet-stream", data: data)
    }

    /// Bytes of a known type: a picture when it is one, otherwise a file.
    static func attachment(_ data: Data, suggestedName: String?, type: UTType?) async throws -> OutgoingAttachment {
        if let type, type.conforms(to: .image), !type.conforms(to: .svg) {
            return try await image(data, suggestedName: suggestedName)
        }
        return try file(data, suggestedName: suggestedName, type: type)
    }

    // MARK: Sources

    /// A photo picked in the photo library.
    static func photo(_ item: PhotosPickerItem) async throws -> OutgoingAttachment {
        guard let data = try await item.loadTransferable(type: Data.self) else { throw Failure.unreadable("The photo") }
        return try await image(data, suggestedName: nil)
    }

    /// A file picked in Files. The URL is security-scoped.
    @concurrent static func pickedFile(_ url: URL) async throws -> OutgoingAttachment {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let values = try? url.resourceValues(forKeys: [.contentTypeKey, .fileSizeKey, .isDirectoryKey])
        let name = url.lastPathComponent
        if values?.isDirectory == true { throw Failure.folder(name) }
        let type = values?.contentType ?? UTType(filenameExtension: url.pathExtension)
        let isImage = type?.conforms(to: .image) == true && type?.conforms(to: .svg) == false
        if let size = values?.fileSize, size > (isImage ? largestImageToRead : OutgoingAttachment.maxBytes) {
            throw Failure.tooLarge(name)
        }
        guard let data = try? Data(contentsOf: url) else { throw Failure.unreadable(name) }
        return try await attachment(data, suggestedName: name, type: type)
    }

    /// A photo just taken with the camera.
    static func cameraPhoto(_ image: UIImage) async throws -> OutgoingAttachment {
        guard let data = image.jpegData(compressionQuality: 0.9) else { throw Failure.unreadable("The photo") }
        return try await self.image(data, suggestedName: "Photo")
    }

    /// What something dragged in from another app turns into.
    enum Dropped {
        case attachment(OutgoingAttachment)
        /// Text or a link, for the message field.
        case text(String)
    }

    /// Reads one dragged item: a picture or file becomes an attachment, words or a link become text.
    static func dropped(_ provider: NSItemProvider) async throws -> Dropped {
        let types = provider.registeredContentTypes
        let name = provider.suggestedName
        if let imageType = types.first(where: { $0.conforms(to: .image) && !$0.conforms(to: .svg) }) {
            return .attachment(try await image(load(provider, imageType), suggestedName: name))
        }
        let dataType = types.first { $0.conforms(to: .data) && !$0.conforms(to: .url) }
        if let dataType, name != nil || !dataType.conforms(to: .text) {
            return .attachment(try file(await load(provider, dataType), suggestedName: name, type: dataType))
        }
        if provider.canLoadObject(ofClass: String.self), let text = try await loadText(provider) {
            return .text(text)
        }
        if provider.canLoadObject(ofClass: URL.self), let url = try await loadURL(provider) {
            return .text(url.absoluteString)
        }
        throw Failure.nothingToAttach
    }

    // MARK: Helpers

    private static func load(_ provider: NSItemProvider, _ type: UTType) async throws -> Data {
        let name = provider.suggestedName ?? "The dropped item"
        return try await withCheckedThrowingContinuation { continuation in
            // The file only exists until this handler returns, so it is read here.
            _ = provider.loadFileRepresentation(for: type, openInPlace: false) { url, _, error in
                guard let url else {
                    continuation.resume(throwing: error ?? Failure.unreadable(name))
                    return
                }
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
                let limit = type.conforms(to: .image) ? largestImageToRead : OutgoingAttachment.maxBytes
                if size > limit {
                    continuation.resume(throwing: Failure.tooLarge(name))
                } else if let data = try? Data(contentsOf: url) {
                    continuation.resume(returning: data)
                } else {
                    continuation.resume(throwing: Failure.unreadable(name))
                }
            }
        }
    }

    private static func loadText(_ provider: NSItemProvider) async throws -> String? {
        try await withCheckedThrowingContinuation { continuation in
            _ = provider.loadObject(ofClass: String.self) { value, error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume(returning: value) }
            }
        }
    }

    private static func loadURL(_ provider: NSItemProvider) async throws -> URL? {
        try await withCheckedThrowingContinuation { continuation in
            _ = provider.loadObject(ofClass: URL.self) { value, error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume(returning: value) }
            }
        }
    }

    /// The extension Hermes would take this picture type under, or nil when it must be converted.
    private static func sendableExtension(_ type: UTType) -> String? {
        let candidates: [(UTType, String)] = [(.png, "png"), (.jpeg, "jpg"), (.gif, "gif"), (.webP, "webp"), (.bmp, "bmp")]
        return candidates.first { type.conforms(to: $0.0) }?.1
    }

    private static func thumbnail(_ source: CGImageSource, maxPixelSize: Int) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private static func jpeg(_ image: CGImage, quality: Double) -> Data? {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }

    /// A plain file name with the right extension.
    static func fileName(_ suggested: String?, fallback: String, extension wanted: String?) -> String {
        var base = (suggested ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        base = (base as NSString).lastPathComponent
        let existing = (base as NSString).pathExtension.lowercased()
        if let wanted, !existing.isEmpty, existing != wanted.lowercased() {
            // A picture converted to JPEG keeps its name but not its old extension.
            base = (base as NSString).deletingPathExtension
        }
        if base.isEmpty { base = fallback }
        guard let wanted, (base as NSString).pathExtension.lowercased() != wanted.lowercased() else { return base }
        return "\(base).\(wanted)"
    }
}

// MARK: - The composer's attachment menu

/// The actions behind the composer's plus button.
struct ChatAttachActions {
    var pickPhotos: () -> Void
    var takePhoto: (() -> Void)?
    var pickFiles: () -> Void
}

/// The plus button at the start of the composer.
struct ChatAttachButton: View {
    let actions: ChatAttachActions
    let diameter: CGFloat

    var body: some View {
        Menu {
            Button(action: actions.pickPhotos) {
                Label("Photo Library", systemImage: "photo.on.rectangle")
            }
            if let takePhoto = actions.takePhoto {
                Button(action: takePhoto) {
                    Label("Take Photo", systemImage: "camera")
                }
            }
            Button(action: actions.pickFiles) {
                Label("Choose File", systemImage: "folder")
            }
        } label: {
            Image(systemName: "plus")
                .font(.hermesSubheadline.weight(.bold))
                .foregroundStyle(.hermesInkSecondary)
                .frame(width: diameter, height: diameter)
                .background(.hermesSurface, in: Circle())
                .overlay(Circle().strokeBorder(.hermesHairline))
                .frame(minWidth: Layout.minTapTarget, minHeight: Layout.minTapTarget)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Add photo or file")
    }
}

// MARK: - What is about to be sent

/// The pictures and files waiting in the composer, each with a button to take it out.
struct ChatAttachmentTray: View {
    let attachments: [OutgoingAttachment]
    /// Items still being read; each shows a spinner until it arrives.
    let preparing: Int
    let remove: (OutgoingAttachment.ID) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: Spacing.sm) {
                ForEach(attachments) { attachment in
                    ChatAttachmentThumbnail(attachment: attachment.shownInComposer, side: 64)
                        .overlay(alignment: .topTrailing) {
                            Button {
                                remove(attachment.id)
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .symbolRenderingMode(.palette)
                                    .foregroundStyle(.white, .black.opacity(0.65))
                                    .font(.title3)
                                    .frame(width: Layout.minTapTarget, height: Layout.minTapTarget, alignment: .topTrailing)
                                    .offset(x: Spacing.xs, y: -Spacing.xs)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Remove \(attachment.name)")
                        }
                }
                ForEach(0..<preparing, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                        .fill(.hermesSurfaceSunken)
                        .frame(width: 64, height: 64)
                        .overlay(ProgressView())
                        .accessibilityLabel("Adding attachment")
                }
            }
            .padding(.top, Spacing.xs)
            .padding(.horizontal, Spacing.xs)
        }
        .scrollIndicators(.hidden)
    }
}

extension OutgoingAttachment {
    var shownInComposer: MessageAttachment { MessageAttachment(kind: kind, name: name, preview: preview) }
}

/// A picture's preview, or a tile naming a file.
struct ChatAttachmentThumbnail: View {
    let attachment: MessageAttachment
    let side: CGFloat
    /// Tint for a file tile, so it reads on the accent bubble as well as on a plain background.
    var onAccent = false

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Radius.md, style: .continuous) }

    var body: some View {
        if attachment.kind == .image, let preview = attachment.preview, let image = UIImage(data: preview) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: side, height: side)
                .clipShape(shape)
                .overlay(shape.strokeBorder(.hermesHairline))
                .accessibilityLabel("Picture \(attachment.name)")
        } else {
            VStack(spacing: Spacing.xxs) {
                Image(systemName: Self.symbol(for: attachment))
                    .font(.title3)
                Text(attachment.name)
                    .font(.hermesCaption)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .multilineTextAlignment(.center)
            }
            .foregroundStyle(onAccent ? Color.hermesOnAccent : .hermesInkSecondary)
            .padding(Spacing.xs)
            .frame(width: side, height: side)
            .background(onAccent ? Color.white.opacity(0.16) : .hermesSurface, in: shape)
            .overlay(shape.strokeBorder(onAccent ? Color.white.opacity(0.3) : .hermesHairline))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(attachment.kind == .image ? "Picture" : "File") \(attachment.name)")
        }
    }

    static func symbol(for attachment: MessageAttachment) -> String {
        if attachment.kind == .image { return "photo" }
        switch (attachment.name as NSString).pathExtension.lowercased() {
        case "pdf": return "doc.richtext"
        case "txt", "md", "rtf": return "doc.plaintext"
        case "csv", "xls", "xlsx", "numbers": return "tablecells"
        case "zip": return "doc.zipper"
        case "mp3", "m4a", "wav": return "waveform"
        case "mov", "mp4": return "film"
        default: return "doc"
        }
    }
}

/// What the transcript lays over itself while something is dragged above it.
struct ChatDropOverlay: View {
    var body: some View {
        RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
            .strokeBorder(.hermesAccent, style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
            .background(.hermesAccentSoft.opacity(0.85), in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
            .overlay {
                Label("Drop to attach", systemImage: "paperclip")
                    .font(.hermesHeadline)
                    .foregroundStyle(.hermesAccentStrong)
            }
            .padding(Spacing.md)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

// MARK: - Camera

/// The system camera, for one photo.
struct ChatCameraPicker: UIViewControllerRepresentable {
    let take: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    static var isAvailable: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: ChatCameraPicker

        init(_ parent: ChatCameraPicker) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage { parent.take(image) }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}
