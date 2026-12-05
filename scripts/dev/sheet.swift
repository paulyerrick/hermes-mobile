// sheet <out.png> <cell-width> <img>...   Tiles screenshots side by side under their file names.
import AppKit

let args = CommandLine.arguments
guard args.count >= 4, let cell = Double(args[2]) else {
    FileHandle.standardError.write("usage: sheet <out.png> <cell-width> <img>...\n".data(using: .utf8)!)
    exit(2)
}
let gap = 12.0, label = 26.0
var items: [(String, NSImage, CGSize)] = []
for path in args[3...] {
    guard var image = NSImage(contentsOfFile: path), var rep = image.representations.first else { continue }
    // SHEET_CROP=<fraction of width>x<fraction of height>: keep only that top-left part of each picture.
    if let crop = ProcessInfo.processInfo.environment["SHEET_CROP"]?.split(separator: "x").compactMap({ Double($0) }), crop.count == 2,
       let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
       let cut = cg.cropping(to: CGRect(x: 0, y: 0, width: Double(cg.width) * crop[0], height: Double(cg.height) * crop[1])) {
        image = NSImage(cgImage: cut, size: NSSize(width: cut.width, height: cut.height))
        rep = NSBitmapImageRep(cgImage: cut)
    }
    let w = Double(rep.pixelsWide), h = Double(rep.pixelsHigh)
    let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
    items.append((name, image, CGSize(width: cell, height: h * cell / w)))
}
guard !items.isEmpty else { exit(1) }
let height = (items.map { $0.2.height }.max() ?? 0) + label + gap
let width = Double(items.count) * (cell + gap) + gap
let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: Int(width), pixelsHigh: Int(height), bitsPerSample: 8, samplesPerPixel: 4,
    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
NSColor(white: 0.45, alpha: 1).setFill()
NSRect(x: 0, y: 0, width: width, height: height).fill()
let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 15, weight: .semibold), .foregroundColor: NSColor.white]
for (index, item) in items.enumerated() {
    let x = gap + Double(index) * (cell + gap)
    (item.0 as NSString).draw(at: NSPoint(x: x, y: height - label + 4), withAttributes: attributes)
    item.1.draw(in: NSRect(x: x, y: height - label - item.2.height, width: item.2.width, height: item.2.height))
}
NSGraphicsContext.restoreGraphicsState()
try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[1]))
print(args[1])
