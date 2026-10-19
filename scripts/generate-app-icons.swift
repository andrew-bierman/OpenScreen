#!/usr/bin/env swift
// Run from repository root with CLANG_MODULE_CACHE_PATH="$PWD/.build/icon-module-cache" swift scripts/generate-app-icons.swift
// Native rendering of original Assets/mark.svg; no downloaded art or dependencies.
// Schema: https://developer.apple.com/library/archive/documentation/Xcode/Reference/xcode_ref-Asset_Catalog_Format/BrandAssetsType.html
import AppKit
import ImageIO
import UniformTypeIdentifiers
let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let original = "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 128 128\"><rect x=\"12\" y=\"24\" width=\"104\" height=\"72\" rx=\"16\" fill=\"#173C53\"/><path d=\"M54 43v34l29-17z\" fill=\"#fff\"/><path d=\"M48 108h32\" fill=\"none\" stroke=\"#173C53\" stroke-width=\"8\" stroke-linecap=\"round\"/></svg>"
let source = try String(contentsOf: root.appendingPathComponent("Assets/mark.svg"), encoding: .utf8)
precondition(source.trimmingCharacters(in: .whitespacesAndNewlines) == original, "SVG changed; update matching native geometry before regenerating")
func metadata(_ path: String, _ fields: [String: Any] = [:]) throws {
 let directory = root.appendingPathComponent(path)
 try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
 var object = fields
 object["info"] = ["author": "org.openscreen", "version": 1]
 try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]).write(to: directory.appendingPathComponent("Contents.json"))
}
func png(_ path: String, _ width: Int, _ height: Int, background: Bool, mark: Bool) throws {
 let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: background ? CGImageAlphaInfo.noneSkipLast.rawValue : CGImageAlphaInfo.premultipliedLast.rawValue)!
 NSGraphicsContext.saveGraphicsState()
 NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
 if background {
  NSColor(srgbRed: 0.96, green: 0.96, blue: 0.95, alpha: 1).setFill()
  NSRect(x: 0, y: 0, width: width, height: height).fill()
 } else { NSGraphicsContext.current!.cgContext.clear(CGRect(x: 0, y: 0, width: width, height: height)) }
 if mark {
  let side = Double(min(width, height)) * 0.82
  let transform = NSAffineTransform()
  transform.translateX(by: (Double(width) - side) / 2, yBy: (Double(height) + side) / 2)
  transform.scaleX(by: side / 128, yBy: -side / 128)
  transform.concat()
  let ink = NSColor(srgbRed: 23 / 255, green: 60 / 255, blue: 83 / 255, alpha: 1)
  ink.setFill()
  NSBezierPath(roundedRect: NSRect(x: 12, y: 24, width: 104, height: 72), xRadius: 16, yRadius: 16).fill()
  NSColor.white.setFill()
  let triangle = NSBezierPath()
  triangle.move(to: NSPoint(x: 54, y: 43)); triangle.line(to: NSPoint(x: 54, y: 77)); triangle.line(to: NSPoint(x: 83, y: 60)); triangle.close(); triangle.fill()
  ink.setStroke()
  let stand = NSBezierPath()
  stand.move(to: NSPoint(x: 48, y: 108)); stand.line(to: NSPoint(x: 80, y: 108)); stand.lineWidth = 8; stand.lineCapStyle = .round; stand.stroke()
 }
 NSGraphicsContext.restoreGraphicsState()
 let destination = CGImageDestinationCreateWithURL(root.appendingPathComponent(path) as CFURL, UTType.png.identifier as CFString, 1, nil)!
 CGImageDestinationAddImage(destination, context.makeImage()!, nil)
 precondition(CGImageDestinationFinalize(destination), "PNG export failed")
}
let ios = "Apps/iOS/Assets.xcassets"
try metadata(ios)
try metadata(ios + "/AppIcon.appiconset", ["images": [["filename": "AppIcon.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"]]])
try png(ios + "/AppIcon.appiconset/AppIcon.png", 1024, 1024, background: true, mark: true)
let tv = "Apps/tvOS/Assets.xcassets"
let brand = tv + "/App Icon & Top Shelf Image.brandassets"
try metadata(tv)
try metadata(brand, ["assets": [
 ["filename": "App Icon - Small.imagestack", "idiom": "tv", "role": "primary-app-icon", "size": "400x240"],
 ["filename": "App Icon - Large.imagestack", "idiom": "tv", "role": "primary-app-icon", "size": "1280x768"],
 ["filename": "Top Shelf Image.imageset", "idiom": "tv", "role": "top-shelf-image", "size": "1920x720"],
 ["filename": "Top Shelf Image Wide.imageset", "idiom": "tv", "role": "top-shelf-image-wide", "size": "2320x720"]]])
for (name, width, height, scales) in [("Small", 400, 240, [1, 2]), ("Large", 1280, 768, [1])] {
 let stack = brand + "/App Icon - \(name).imagestack"
 try metadata(stack, ["layers": [["filename": "Front.imagestacklayer"], ["filename": "Back.imagestacklayer"]]])
 for layer in ["Front", "Back"] {
  let path = stack + "/\(layer).imagestacklayer"
  try metadata(path)
  try metadata(path + "/Content.imageset", ["images": scales.map { ["filename": "\(layer)@\($0)x.png", "idiom": "tv", "scale": "\($0)x"] }])
  for scale in scales { try png(path + "/Content.imageset/\(layer)@\(scale)x.png", width * scale, height * scale, background: layer == "Back", mark: layer == "Front") }
 }
}
for (name, width) in [("Top Shelf Image", 1920), ("Top Shelf Image Wide", 2320)] {
 let path = brand + "/\(name).imageset"
 try metadata(path, ["images": [1, 2].map { ["filename": "TopShelf@\($0)x.png", "idiom": "tv", "scale": "\($0)x"] }])
 for scale in [1, 2] { try png(path + "/TopShelf@\(scale)x.png", width * scale, 720 * scale, background: true, mark: true) }
}
print("Generated iOS icon and tvOS layered icons/top shelf from Assets/mark.svg")
