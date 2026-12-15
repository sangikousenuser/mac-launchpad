import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: swift generate_icon.swift <output_iconset_dir>\n", stderr)
    exit(1)
}

let outputDir = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

func drawLaunchpadIcon(size: Int) -> NSImage {
    let s = CGFloat(size)
    let image = NSImage(size: NSSize(width: s, height: s))
    image.lockFocus()
    defer { image.unlockFocus() }

    guard let ctx = NSGraphicsContext.current?.cgContext else { return image }
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    // macOS Big Sur+ icon inset (~9.5% margin)
    let inset = s * 0.092
    let cardRect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let cardRadius = cardRect.width * 0.225

    // Drop shadow
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -s * 0.02),
        blur: s * 0.04,
        color: NSColor(calibratedWhite: 0.0, alpha: 0.32).cgColor
    )
    let cardPath = CGPath(roundedRect: cardRect, cornerWidth: cardRadius, cornerHeight: cardRadius, transform: nil)
    ctx.addPath(cardPath)
    ctx.setFillColor(NSColor(calibratedWhite: 0.96, alpha: 1.0).cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    // Base metallic silver/white gradient inside squircle
    ctx.saveGState()
    ctx.addPath(cardPath)
    ctx.clip()

    let bgColors = [
        NSColor(calibratedRed: 0.96, green: 0.97, blue: 0.99, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.84, green: 0.86, blue: 0.90, alpha: 1.0).cgColor
    ] as CFArray
    if let bgGrad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: bgColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            bgGrad,
            start: CGPoint(x: cardRect.midX, y: cardRect.maxY),
            end: CGPoint(x: cardRect.midX, y: cardRect.minY),
            options: []
        )
    }

    // Subtle inner rim highlight
    ctx.addPath(cardPath)
    ctx.setStrokeColor(NSColor(calibratedWhite: 1.0, alpha: 0.65).cgColor)
    ctx.setLineWidth(max(1.0, s * 0.012))
    ctx.strokePath()

    // 3x3 vibrant Launchpad tile grid (ordered top-to-bottom, left-to-right)
    let tilePalette: [(NSColor, NSColor)] = [
        // Row 1 (top): Pink/Coral, Orange, Warm Yellow
        (NSColor(calibratedRed: 1.00, green: 0.36, blue: 0.48, alpha: 1), NSColor(calibratedRed: 0.90, green: 0.16, blue: 0.32, alpha: 1)),
        (NSColor(calibratedRed: 1.00, green: 0.64, blue: 0.22, alpha: 1), NSColor(calibratedRed: 0.95, green: 0.42, blue: 0.08, alpha: 1)),
        (NSColor(calibratedRed: 1.00, green: 0.85, blue: 0.24, alpha: 1), NSColor(calibratedRed: 0.95, green: 0.68, blue: 0.06, alpha: 1)),
        // Row 2 (mid): Green, Mint/Teal, Sky Blue
        (NSColor(calibratedRed: 0.34, green: 0.86, blue: 0.42, alpha: 1), NSColor(calibratedRed: 0.14, green: 0.68, blue: 0.28, alpha: 1)),
        (NSColor(calibratedRed: 0.20, green: 0.82, blue: 0.78, alpha: 1), NSColor(calibratedRed: 0.06, green: 0.62, blue: 0.66, alpha: 1)),
        (NSColor(calibratedRed: 0.24, green: 0.68, blue: 1.00, alpha: 1), NSColor(calibratedRed: 0.06, green: 0.44, blue: 0.92, alpha: 1)),
        // Row 3 (bottom): Indigo, Purple, Magenta
        (NSColor(calibratedRed: 0.42, green: 0.46, blue: 1.00, alpha: 1), NSColor(calibratedRed: 0.26, green: 0.28, blue: 0.88, alpha: 1)),
        (NSColor(calibratedRed: 0.72, green: 0.40, blue: 0.98, alpha: 1), NSColor(calibratedRed: 0.52, green: 0.20, blue: 0.84, alpha: 1)),
        (NSColor(calibratedRed: 0.98, green: 0.38, blue: 0.76, alpha: 1), NSColor(calibratedRed: 0.82, green: 0.16, blue: 0.56, alpha: 1))
    ]

    let gridPadding = cardRect.width * 0.135
    let tileGap = cardRect.width * 0.065
    let tileSize = (cardRect.width - gridPadding * 2 - tileGap * 2) / 3.0
    let tileRadius = tileSize * 0.24

    for row in 0..<3 {
        for col in 0..<3 {
            let idx = row * 3 + col
            let (topColor, bottomColor) = tilePalette[idx]

            // CoreGraphics origin is bottom-left, so flip row
            let x = cardRect.minX + gridPadding + CGFloat(col) * (tileSize + tileGap)
            let y = cardRect.maxY - gridPadding - tileSize - CGFloat(row) * (tileSize + tileGap)
            let tileRect = CGRect(x: x, y: y, width: tileSize, height: tileSize)
            let tilePath = CGPath(roundedRect: tileRect, cornerWidth: tileRadius, cornerHeight: tileRadius, transform: nil)

            // Tile subtle drop shadow
            ctx.saveGState()
            ctx.setShadow(
                offset: CGSize(width: 0, height: -s * 0.008),
                blur: s * 0.015,
                color: NSColor(calibratedWhite: 0, alpha: 0.22).cgColor
            )
            ctx.addPath(tilePath)
            ctx.setFillColor(bottomColor.cgColor)
            ctx.fillPath()
            ctx.restoreGState()

            // Tile vertical gradient
            ctx.saveGState()
            ctx.addPath(tilePath)
            ctx.clip()
            let colors = [topColor.cgColor, bottomColor.cgColor] as CFArray
            if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0.0, 1.0]) {
                ctx.drawLinearGradient(
                    grad,
                    start: CGPoint(x: tileRect.midX, y: tileRect.maxY),
                    end: CGPoint(x: tileRect.midX, y: tileRect.minY),
                    options: []
                )
            }
            // Top subtle specular gloss
            let glossRect = CGRect(x: tileRect.minX, y: tileRect.midY, width: tileRect.width, height: tileRect.height * 0.5)
            ctx.setFillColor(NSColor(calibratedWhite: 1.0, alpha: 0.14).cgColor)
            ctx.fill(glossRect)
            ctx.restoreGState()
        }
    }

    ctx.restoreGState()
    return image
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
    let img = drawLaunchpadIcon(size: px)
    guard let tiff = img.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff),
          let png = rep.representation(using: .png, properties: [:]) else {
        fputs("Failed to render \(filename)\n", stderr)
        exit(1)
    }
    try png.write(to: outputDir.appendingPathComponent(filename))
}
