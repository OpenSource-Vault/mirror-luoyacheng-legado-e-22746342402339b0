import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

enum IconError: Error { case arguments, input, context, output }
guard CommandLine.arguments.count == 3 else { throw IconError.arguments }
let input = URL(fileURLWithPath: CommandLine.arguments[1])
let output = URL(fileURLWithPath: CommandLine.arguments[2])
guard let source = CGImageSourceCreateWithURL(input as CFURL, nil),
      let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
    throw IconError.input
}
// Use a supported 32-bit RGB layout without alpha; AppKit 24-bit drawing contexts
// are not reliably supported. Preserve artwork and aspect ratio.
guard let space = CGColorSpace(name: CGColorSpace.sRGB),
      let context = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8,
                              bytesPerRow: 4096, space: space,
                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
    throw IconError.context
}
context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
context.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024))
let scale = min(1024.0 / CGFloat(image.width), 1024.0 / CGFloat(image.height))
let width = CGFloat(image.width) * scale
let height = CGFloat(image.height) * scale
context.interpolationQuality = .high
context.draw(image, in: CGRect(x: (1024-width)/2, y: (1024-height)/2, width: width, height: height))
try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
guard let rendered = context.makeImage(),
      let destination = CGImageDestinationCreateWithURL(output as CFURL, UTType.png.identifier as CFString, 1, nil) else {
    throw IconError.output
}
CGImageDestinationAddImage(destination, rendered, nil)
guard CGImageDestinationFinalize(destination) else { throw IconError.output }
print("Original icon converted to 1024x1024 RGB PNG")
