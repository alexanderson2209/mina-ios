// make_icon.swift ICNS RRGGBB OUT.png: the Mac icon's largest image, centred on a solid 1024x1024 square.
// iOS icons can't have see-through parts. Scaled without smoothing, so pixel art stays sharp.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
guard args.count == 4, let rgb = Int(args[2], radix: 16),
      let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: args[1]) as CFURL, nil),
      let art = (0..<CGImageSourceGetCount(source)).compactMap({ CGImageSourceCreateImageAtIndex(source, $0, nil) })
          .max(by: { $0.width < $1.width }),
      let space = CGColorSpace(name: CGColorSpace.sRGB),
      let context = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
else { fatalError("usage: make_icon.swift ICNS RRGGBB OUT.png") }

let part = { (shift: Int) in CGFloat((rgb >> shift) & 255) / 255 }
context.setFillColor(CGColor(colorSpace: space, components: [part(16), part(8), part(0), 1])!)
context.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024))
context.interpolationQuality = art.width < 1024 ? .none : .high
context.draw(art, in: CGRect(x: 128, y: 128, width: 768, height: 768))
let out = CGImageDestinationCreateWithURL(URL(fileURLWithPath: args[3]) as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(out, context.makeImage()!, nil)
guard CGImageDestinationFinalize(out) else { fatalError("could not write \(args[3])") }
