#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

// Renders a crisp minimalist macOS AppIcon.appiconset for Purr:
// deep obsidian squircle + subtle top gloss + glowing waveform bars + tiny cat-ear silhouette.

let outputDir = URL(fileURLWithPath: CommandLine.arguments.count > 1
    ? CommandLine.arguments[1]
    : "App/Resources/Assets.xcassets/AppIcon.appiconset")

let fm = FileManager.default
try fm.createDirectory(at: outputDir, withIntermediateDirectories: true)

// Parent Assets.xcassets Contents.json
let assetsRoot = outputDir.deletingLastPathComponent()
let assetsContents = """
{
  "info" : {
    "author" : "xcode",
    "version" : 1
  }
}
"""
try assetsContents.write(to: assetsRoot.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)

func renderIcon(pixelSize: Int) -> Data {
    let size = CGFloat(pixelSize)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
        data: nil,
        width: pixelSize,
        height: pixelSize,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        fatalError("Failed to create CGContext")
    }

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    // macOS Big Sur / Sonoma icon grid inset (~9.7% margin) & continuous squircle corner radius (~22.5%)
    let inset = size * 0.095
    let cardRect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let cornerRadius = cardRect.width * 0.225
    let cardPath = CGPath(roundedRect: cardRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

    // Drop shadow behind icon tile
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -size * 0.015), blur: size * 0.035, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.35))
    ctx.addPath(cardPath)
    ctx.setFillColor(CGColor(red: 0.08, green: 0.09, blue: 0.13, alpha: 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // Clip to squircle for gradient fill + lighting
    ctx.saveGState()
    ctx.addPath(cardPath)
    ctx.clip()

    // Deep midnight-indigo vertical gradient
    let bgColors = [
        CGColor(red: 0.16, green: 0.17, blue: 0.26, alpha: 1.0),
        CGColor(red: 0.06, green: 0.07, blue: 0.11, alpha: 1.0)
    ] as CFArray
    if let bgGradient = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            bgGradient,
            start: CGPoint(x: size * 0.5, y: cardRect.maxY),
            end: CGPoint(x: size * 0.5, y: cardRect.minY),
            options: []
        )
    }

    // Subtle radial accent glow in center
    let glowColors = [
        CGColor(red: 0.38, green: 0.45, blue: 1.0, alpha: 0.30),
        CGColor(red: 0.38, green: 0.45, blue: 1.0, alpha: 0.0)
    ] as CFArray
    if let glow = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 1.0]) {
        ctx.drawRadialGradient(
            glow,
            startCenter: CGPoint(x: size * 0.5, y: size * 0.52),
            startRadius: 0,
            endCenter: CGPoint(x: size * 0.5, y: size * 0.52),
            endRadius: cardRect.width * 0.55,
            options: []
        )
    }

    // Subtle top bevel rim
    ctx.addPath(cardPath)
    ctx.setStrokeColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.14))
    ctx.setLineWidth(max(1.0, size * 0.012))
    ctx.strokePath()

    // Minimalist Dynamic-Island-inspired dark pill with subtle cat-ear notches at top
    let cx = size * 0.5
    let cy = size * 0.50

    // Crisp 5-bar Purr voice waveform (center tallest, symmetric)
    let barHeights: [CGFloat] = [0.16, 0.32, 0.46, 0.32, 0.16]
    let barWidth = cardRect.width * 0.078
    let barSpacing = cardRect.width * 0.052
    let totalW = CGFloat(barHeights.count) * barWidth + CGFloat(barHeights.count - 1) * barSpacing
    let startX = cx - totalW / 2

    // Accent recording dot nestled cleanly above center-left (like our Notch island)
    let dotRadius = cardRect.width * 0.042
    let dotCenter = CGPoint(x: cx, y: cardRect.maxY - cardRect.height * 0.175)
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: size * 0.03, color: CGColor(red: 1.0, green: 0.25, blue: 0.22, alpha: 0.85))
    ctx.setFillColor(CGColor(red: 1.0, green: 0.30, blue: 0.26, alpha: 1.0))
    ctx.fillEllipse(in: CGRect(
        x: dotCenter.x - dotRadius,
        y: dotCenter.y - dotRadius,
        width: dotRadius * 2,
        height: dotRadius * 2
    ))
    ctx.restoreGState()

    // Waveform bars with bright white-to-ice-blue gradient
    for (i, hFrac) in barHeights.enumerated() {
        let h = cardRect.height * hFrac
        let x = startX + CGFloat(i) * (barWidth + barSpacing)
        let y = (cy - cardRect.height * 0.04) - h / 2
        let rect = CGRect(x: x, y: y, width: barWidth, height: h)
        let barPath = CGPath(roundedRect: rect, cornerWidth: barWidth / 2, cornerHeight: barWidth / 2, transform: nil)

        ctx.saveGState()
        ctx.addPath(barPath)
        ctx.clip()
        let barColors = [
            CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.98),
            CGColor(red: 0.72, green: 0.80, blue: 1.0, alpha: 0.92)
        ] as CFArray
        if let g = CGGradient(colorsSpace: colorSpace, colors: barColors, locations: [0.0, 1.0]) {
            ctx.drawLinearGradient(
                g,
                start: CGPoint(x: rect.midX, y: rect.maxY),
                end: CGPoint(x: rect.midX, y: rect.minY),
                options: []
            )
        }
        ctx.restoreGState()
    }

    ctx.restoreGState()

    guard let cgImage = ctx.makeImage() else {
        fatalError("Failed to create CGImage")
    }
    let rep = NSBitmapImageRep(cgImage: cgImage)
    guard let png = rep.representation(using: .png, properties: [:]) else {
        fatalError("Failed to encode PNG")
    }
    return png
}

let specs: [(size: Int, scale: Int)] = [
    (16, 1), (16, 2),
    (32, 1), (32, 2),
    (128, 1), (128, 2),
    (256, 1), (256, 2),
    (512, 1), (512, 2)
]

var imagesJSON: [[String: String]] = []
for spec in specs {
    let pixels = spec.size * spec.scale
    let filename = "icon_\(spec.size)x\(spec.size)@\(spec.scale)x.png"
    let data = renderIcon(pixelSize: pixels)
    try data.write(to: outputDir.appendingPathComponent(filename))
    imagesJSON.append([
        "filename": filename,
        "idiom": "mac",
        "scale": "\(spec.scale)x",
        "size": "\(spec.size)x\(spec.size)"
    ])
}

let iconsetContents: [String: Any] = [
    "images": imagesJSON,
    "info": [
        "author": "xcode",
        "version": 1
    ]
]
let jsonData = try JSONSerialization.data(withJSONObject: iconsetContents, options: [.prettyPrinted, .sortedKeys])
try jsonData.write(to: outputDir.appendingPathComponent("Contents.json"))
print("Generated AppIcon.appiconset in \(outputDir.path)")
