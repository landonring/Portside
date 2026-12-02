#!/usr/bin/env swift

import AppKit
import Foundation

// Draws the 1024pt source icon: a dark squircle with three "service" rows.
// Reproducible so the icon can be regenerated instead of hand-edited.

let size = 1024
let outputPath = CommandLine.arguments.count > 1
    ? CommandLine.arguments[1]
    : "Sources/Portside/Resources/icon-1024.png"

guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
      let context = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
      ) else {
    FileHandle.standardError.write(Data("Could not create bitmap context\n".utf8))
    exit(1)
}

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: colorSpace, components: [r, g, b, a])!
}

context.clear(CGRect(x: 0, y: 0, width: size, height: size))

// MARK: - Squircle body

let inset: CGFloat = 100
let bodyRect = CGRect(
    x: inset,
    y: inset,
    width: CGFloat(size) - inset * 2,
    height: CGFloat(size) - inset * 2
)
let cornerRadius = bodyRect.width * 0.2237
let body = CGPath(
    roundedRect: bodyRect,
    cornerWidth: cornerRadius,
    cornerHeight: cornerRadius,
    transform: nil
)

context.saveGState()
context.addPath(body)
context.clip()

let background = CGGradient(
    colorsSpace: colorSpace,
    colors: [color(0.13, 0.18, 0.24), color(0.05, 0.07, 0.10)] as CFArray,
    locations: [0, 1]
)!
context.drawLinearGradient(
    background,
    start: CGPoint(x: bodyRect.midX, y: bodyRect.maxY),
    end: CGPoint(x: bodyRect.midX, y: bodyRect.minY),
    options: []
)

// Soft teal glow behind the top row.
let glow = CGGradient(
    colorsSpace: colorSpace,
    colors: [color(0.20, 0.85, 0.70, 0.40), color(0.20, 0.85, 0.70, 0.0)] as CFArray,
    locations: [0, 1]
)!
let glowCenter = CGPoint(x: bodyRect.minX + 170, y: bodyRect.maxY - 130)
context.drawRadialGradient(
    glow,
    startCenter: glowCenter,
    startRadius: 0,
    endCenter: glowCenter,
    endRadius: 560,
    options: []
)

// MARK: - Service rows

struct Row {
    let dot: CGColor
    let barAlpha: CGFloat
    let barWidth: CGFloat
}

let rows: [Row] = [
    Row(dot: color(0.22, 0.85, 0.62), barAlpha: 0.92, barWidth: 520),
    Row(dot: color(0.38, 0.68, 0.98), barAlpha: 0.58, barWidth: 430),
    Row(dot: color(1, 1, 1, 0.26), barAlpha: 0.30, barWidth: 480)
]

let rowHeight: CGFloat = 58
let rowSpacing: CGFloat = 74
let leftEdge = bodyRect.minX + 92
let dotDiameter: CGFloat = 58
let totalHeight = CGFloat(rows.count) * rowHeight + CGFloat(rows.count - 1) * rowSpacing
var rowTop = bodyRect.midY + totalHeight / 2

for row in rows {
    let centerY = rowTop - rowHeight / 2
    let dotRect = CGRect(
        x: leftEdge,
        y: centerY - dotDiameter / 2,
        width: dotDiameter,
        height: dotDiameter
    )

    // Glow ring behind the dot for the "live" row.
    if row.barAlpha > 0.9 {
        context.setFillColor(color(0.22, 0.85, 0.62, 0.22))
        context.fillEllipse(in: dotRect.insetBy(dx: -16, dy: -16))
    }

    context.setFillColor(row.dot)
    context.fillEllipse(in: dotRect)

    let barRect = CGRect(
        x: leftEdge + dotDiameter + 40,
        y: centerY - rowHeight / 2,
        width: row.barWidth,
        height: rowHeight
    )
    context.setFillColor(color(1, 1, 1, row.barAlpha))
    context.addPath(CGPath(roundedRect: barRect, cornerWidth: rowHeight / 2, cornerHeight: rowHeight / 2, transform: nil))
    context.fillPath()

    rowTop -= rowHeight + rowSpacing
}

context.restoreGState()

// MARK: - Write PNG

guard let image = context.makeImage() else {
    FileHandle.standardError.write(Data("Could not render icon\n".utf8))
    exit(1)
}

let representation = NSBitmapImageRep(cgImage: image)
guard let png = representation.representation(using: .png, properties: [:]) else {
    FileHandle.standardError.write(Data("Could not encode PNG\n".utf8))
    exit(1)
}

let destination = URL(fileURLWithPath: outputPath)
try? FileManager.default.createDirectory(
    at: destination.deletingLastPathComponent(),
    withIntermediateDirectories: true
)
try png.write(to: destination)
print("Wrote \(outputPath)")
