#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation
import ImageIO

let arguments = CommandLine.arguments
let svgPath = arguments.count > 1 ? arguments[1] : "Packaging/AppIcon.svg"
let icnsPath = arguments.count > 2 ? arguments[2] : "AppIcon.icns"
let svgURL = URL(fileURLWithPath: svgPath)
let icnsURL = URL(fileURLWithPath: icnsPath)

guard FileManager.default.fileExists(atPath: svgURL.path) else {
    fputs("SVG icon source not found at \(svgURL.path)\n", stderr)
    exit(1)
}

guard let svgImage = NSImage(contentsOf: svgURL) else {
    fputs("Failed to load SVG image from \(svgURL.path)\n", stderr)
    exit(1)
}

func rasterizeSVG(_ image: NSImage, pixelSize: Int) -> Data? {
    let size = CGFloat(pixelSize)
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelSize,
        pixelsHigh: pixelSize,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        return nil
    }
    rep.size = NSSize(width: size, height: size)

    NSGraphicsContext.saveGraphicsState()
    guard let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else {
        NSGraphicsContext.restoreGraphicsState()
        return nil
    }
    NSGraphicsContext.current = nsCtx
    nsCtx.imageInterpolation = .high

    let targetRect = NSRect(x: 0, y: 0, width: size, height: size)
    NSColor.clear.setFill()
    targetRect.fill()

    image.draw(
        in: targetRect,
        from: .zero,
        operation: .sourceOver,
        fraction: 1.0,
        respectFlipped: false,
        hints: [.interpolation: NSNumber(value: NSImageInterpolation.high.rawValue)]
    )

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

func appendUInt32BigEndian(_ value: UInt32, to data: inout Data) {
    var be = value.bigEndian
    withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
}

let icnsEntries: [(osType: String, pixels: Int)] = [
    ("icp4", 16),
    ("ic11", 32),
    ("icp5", 32),
    ("ic12", 64),
    ("ic07", 128),
    ("ic13", 256),
    ("ic08", 256),
    ("ic14", 512),
    ("ic09", 512),
    ("ic10", 1024),
]

var pngCache: [Int: Data] = [:]
var body = Data()

for entry in icnsEntries {
    let pngData: Data
    if let cached = pngCache[entry.pixels] {
        pngData = cached
    } else {
        guard let rendered = rasterizeSVG(svgImage, pixelSize: entry.pixels) else {
            fputs("Failed to rasterize SVG at \(entry.pixels)px\n", stderr)
            exit(1)
        }
        pngCache[entry.pixels] = rendered
        pngData = rendered
    }

    body.append(contentsOf: entry.osType.utf8)
    appendUInt32BigEndian(UInt32(8 + pngData.count), to: &body)
    body.append(pngData)
}

var icnsData = Data()
icnsData.append(contentsOf: "icns".utf8)
appendUInt32BigEndian(UInt32(8 + body.count), to: &icnsData)
icnsData.append(body)

try FileManager.default.createDirectory(
    at: icnsURL.deletingLastPathComponent(),
    withIntermediateDirectories: true
)
try icnsData.write(to: icnsURL)

guard let source = CGImageSourceCreateWithURL(icnsURL as CFURL, nil),
      CGImageSourceGetCount(source) == icnsEntries.count else {
    fputs("Failed to validate generated ICNS at \(icnsURL.path)\n", stderr)
    exit(1)
}

print("Generated \(icnsURL.path) (\(icnsData.count) bytes, \(icnsEntries.count) representations)")
