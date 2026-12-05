// qr.swift — QR code helper for `hermes-mobile`. CoreImage only, no dependencies.
//
//   swift qr.swift encode <out.png> [--size 1024]   message on stdin -> PNG
//   swift qr.swift decode <in.png>                  PNG -> message on stdout
//
// `encode` reads the message from stdin, never from an argument, so a pairing
// link (which carries the access token) never shows up in the process list.
// After writing the PNG it decodes it again and fails unless the result is
// byte-for-byte the input, so a code that reaches the screen is known to scan.
//
// Exit codes: 0 ok, 1 failure, 2 usage.

import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

func fail(_ message: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data(("qr: " + message + "\n").utf8))
    exit(code)
}

func usage() -> Never {
    fail("usage: qr.swift encode <out.png> [--size N] < message   |   qr.swift decode <in.png>", code: 2)
}

/// Module matrix -> crisp PNG: every module becomes a whole number of pixels,
/// with the 4-module quiet zone the QR standard asks for on every side.
func render(_ message: Data, size: Int) -> CGImage {
    guard let filter = CIFilter(name: "CIQRCodeGenerator") else { fail("CoreImage has no QR generator on this system") }
    filter.setValue(message, forKey: "inputMessage")
    filter.setValue("M", forKey: "inputCorrectionLevel")
    guard let output = filter.outputImage else {
        fail("the message is too long for a QR code (\(message.count) bytes)")
    }
    let context = CIContext(options: [.useSoftwareRenderer: true])
    // CoreImage adds its own 1-module border; crop to the bare matrix so the
    // quiet zone below is exact.
    let matrix = output.extent.insetBy(dx: 1, dy: 1)
    guard let modules = context.createCGImage(output, from: matrix) else { fail("could not rasterize the QR code") }

    let count = modules.width
    let quiet = 4
    let scale = max(4, size / (count + quiet * 2))
    let side = (count + quiet * 2) * scale

    guard let canvas = CGContext(
        data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
    ) else { fail("could not allocate a \(side)×\(side) bitmap") }
    canvas.setFillColor(gray: 1, alpha: 1)
    canvas.fill(CGRect(x: 0, y: 0, width: side, height: side))
    canvas.interpolationQuality = .none
    canvas.draw(modules, in: CGRect(x: quiet * scale, y: quiet * scale, width: count * scale, height: count * scale))
    guard let image = canvas.makeImage() else { fail("could not finish the QR bitmap") }
    return image
}

func writePNG(_ image: CGImage, to path: String) {
    let url = URL(fileURLWithPath: path)
    // Create the file ourselves, owner-only, before ImageIO writes into it.
    guard FileManager.default.createFile(atPath: path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
        fail("cannot write \(path)")
    }
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        fail("cannot write \(path)")
    }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { fail("cannot write \(path)") }
    try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
}

func decode(_ path: String) -> String? {
    guard let image = CIImage(contentsOf: URL(fileURLWithPath: path)) else { return nil }
    let detector = CIDetector(
        ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
    let codes = (detector?.features(in: image) ?? []).compactMap { ($0 as? CIQRCodeFeature)?.messageString }
    return codes.first
}

let arguments = Array(CommandLine.arguments.dropFirst())
guard arguments.count >= 2 else { usage() }

switch arguments[0] {
case "encode":
    var size = 1024
    if arguments.count == 4, arguments[2] == "--size", let value = Int(arguments[3]), (128...4096).contains(value) {
        size = value
    } else if arguments.count != 2 {
        usage()
    }
    let input = FileHandle.standardInput.readDataToEndOfFile()
    guard let text = String(data: input, encoding: .utf8)?.trimmingCharacters(in: .newlines), !text.isEmpty else {
        fail("nothing to encode: pass the message on stdin")
    }
    writePNG(render(Data(text.utf8), size: size), to: arguments[1])
    guard decode(arguments[1]) == text else {
        try? FileManager.default.removeItem(atPath: arguments[1])
        fail("the code did not read back correctly, so it was not kept")
    }

case "decode":
    guard arguments.count == 2 else { usage() }
    guard let text = decode(arguments[1]) else { fail("no QR code found in \(arguments[1])") }
    print(text)

default:
    usage()
}
