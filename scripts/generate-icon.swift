#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

/// Generates a crisp macOS squircle iconset and compiles it into `Resources/AppIcon.icns`.
let rootDir = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : FileManager.default.currentDirectoryPath)
let resourcesDir = rootDir.appendingPathComponent("Resources", isDirectory: true)
let iconsetDir = resourcesDir.appendingPathComponent("AppIcon.iconset", isDirectory: true)
let icnsPath = resourcesDir.appendingPathComponent("AppIcon.icns")

try FileManager.default.createDirectory(at: iconsetDir, withIntermediateDirectories: true)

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
    ctx.interpolationQuality = .high

    // macOS icon padding (~9.7% inset on each side for authentic Dock/Finder optical balance)
    let inset = size * 0.095
    let cardRect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let cornerRadius = cardRect.width * 0.225

    // Subtle drop shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -size * 0.018), blur: size * 0.045, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.32))
    let outerPath = CGPath(roundedRect: cardRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
    ctx.addPath(outerPath)
    ctx.setFillColor(CGColor(red: 0.08, green: 0.10, blue: 0.16, alpha: 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // Clip to squircle card
    ctx.saveGState()
    ctx.addPath(outerPath)
    ctx.clip()

    // Deep midnight slate-to-indigo gradient background
    let bgColors = [
        CGColor(red: 0.07, green: 0.09, blue: 0.15, alpha: 1.0),
        CGColor(red: 0.11, green: 0.14, blue: 0.24, alpha: 1.0),
        CGColor(red: 0.06, green: 0.08, blue: 0.14, alpha: 1.0)
    ] as CFArray
    if let bgGrad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.55, 1.0]) {
        ctx.drawLinearGradient(
            bgGrad,
            start: CGPoint(x: cardRect.minX, y: cardRect.maxY),
            end: CGPoint(x: cardRect.maxX, y: cardRect.minY),
            options: []
        )
    }

    // Subtle top ambient radial glow
    let glowColors = [
        CGColor(red: 0.28, green: 0.56, blue: 0.98, alpha: 0.28),
        CGColor(red: 0.28, green: 0.56, blue: 0.98, alpha: 0.0)
    ] as CFArray
    if let glow = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 1.0]) {
        ctx.drawRadialGradient(
            glow,
            startCenter: CGPoint(x: cardRect.midX, y: cardRect.maxY - cardRect.height * 0.15),
            startRadius: 0,
            endCenter: CGPoint(x: cardRect.midX, y: cardRect.maxY - cardRect.height * 0.15),
            endRadius: cardRect.width * 0.72,
            options: []
        )
    }

    // Gauge geometry (centered slightly below midpoint for visual harmony)
    let center = CGPoint(x: cardRect.midX, y: cardRect.midY - cardRect.height * 0.02)
    let radius = cardRect.width * 0.305
    let strokeWidth = cardRect.width * 0.082

    // Background track arc (210° to -30° = 240° sweep)
    let startAngle = CGFloat.pi * 1.18
    let endAngle = -CGFloat.pi * 0.18
    ctx.setLineWidth(strokeWidth)
    ctx.setLineCap(.round)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.12))
    ctx.addArc(center: center, radius: radius, startAngle: startAngle, endAngle: endAngle, clockwise: true)
    ctx.strokePath()

    // 3 Agent-colored arc segments: Antigravity Blue, Codex Emerald, Grok Amber
    let segments: [(CGFloat, CGFloat, CGColor)] = [
        (CGFloat.pi * 1.18, CGFloat.pi * 0.78, CGColor(red: 0.28, green: 0.58, blue: 1.0, alpha: 1.0)),
        (CGFloat.pi * 0.68, CGFloat.pi * 0.28, CGColor(red: 0.16, green: 0.80, blue: 0.56, alpha: 1.0)),
        (CGFloat.pi * 0.18, -CGFloat.pi * 0.12, CGColor(red: 0.98, green: 0.60, blue: 0.22, alpha: 1.0))
    ]
    for (sAng, eAng, color) in segments {
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: size * 0.025, color: color.copy(alpha: 0.55))
        ctx.setLineWidth(strokeWidth)
        ctx.setLineCap(.round)
        ctx.setStrokeColor(color)
        ctx.addArc(center: center, radius: radius, startAngle: sAng, endAngle: eAng, clockwise: true)
        ctx.strokePath()
        ctx.restoreGState()
    }

    // Sleek gauge needle pointing toward top-right (~55°)
    let needleAngle = CGFloat.pi * 0.32
    let needleLen = radius * 0.76
    let tip = CGPoint(
        x: center.x + cos(needleAngle) * needleLen,
        y: center.y + sin(needleAngle) * needleLen
    )
    ctx.saveGState()
    ctx.setLineWidth(cardRect.width * 0.044)
    ctx.setLineCap(.round)
    ctx.setStrokeColor(CGColor(red: 0.96, green: 0.98, blue: 1.0, alpha: 0.95))
    ctx.move(to: center)
    ctx.addLine(to: tip)
    ctx.strokePath()
    ctx.restoreGState()

    // Center hub dot
    let hubRadius = cardRect.width * 0.068
    ctx.setFillColor(CGColor(red: 0.97, green: 0.98, blue: 1.0, alpha: 1.0))
    ctx.fillEllipse(in: CGRect(x: center.x - hubRadius, y: center.y - hubRadius, width: hubRadius * 2, height: hubRadius * 2))

    // Bottom mini pill bar (echoing the Floating HUD Pill!)
    let pillW = cardRect.width * 0.44
    let pillH = cardRect.height * 0.095
    let pillRect = CGRect(x: cardRect.midX - pillW / 2, y: cardRect.minY + cardRect.height * 0.13, width: pillW, height: pillH)
    let pillPath = CGPath(roundedRect: pillRect, cornerWidth: pillH / 2, cornerHeight: pillH / 2, transform: nil)
    ctx.addPath(pillPath)
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.14))
    ctx.fillPath()

    // Three tiny status dots inside the bottom pill
    let dotR = pillH * 0.24
    let dotColors = [
        CGColor(red: 0.28, green: 0.58, blue: 1.0, alpha: 1.0),
        CGColor(red: 0.16, green: 0.80, blue: 0.56, alpha: 1.0),
        CGColor(red: 0.98, green: 0.60, blue: 0.22, alpha: 1.0)
    ]
    for (idx, dc) in dotColors.enumerated() {
        let dx = pillRect.midX + CGFloat(idx - 1) * (pillW * 0.25)
        ctx.setFillColor(dc)
        ctx.fillEllipse(in: CGRect(x: dx - dotR, y: pillRect.midY - dotR, width: dotR * 2, height: dotR * 2))
    }

    // Crisp inner glass rim border
    ctx.addPath(outerPath)
    ctx.setLineWidth(max(1.0, size * 0.009))
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.18))
    ctx.strokePath()

    ctx.restoreGState()

    guard let cgImage = ctx.makeImage() else {
        fatalError("Failed to make CGImage")
    }
    let rep = NSBitmapImageRep(cgImage: cgImage)
    guard let png = rep.representation(using: .png, properties: [:]) else {
        fatalError("Failed to encode PNG")
    }
    return png
}

let specs: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for (filename, px) in specs {
    let data = renderIcon(pixelSize: px)
    try data.write(to: iconsetDir.appendingPathComponent(filename))
}

let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", iconsetDir.path, "-o", icnsPath.path]
try proc.run()
proc.waitUntilExit()
guard proc.terminationStatus == 0 else {
    fatalError("iconutil failed with exit code \(proc.terminationStatus)")
}

// Clean up intermediate .iconset directory to keep repo tidy
try? FileManager.default.removeItem(at: iconsetDir)
print("Generated \(icnsPath.path)")
