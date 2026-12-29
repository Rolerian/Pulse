import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let output = URL(fileURLWithPath: CommandLine.arguments[1])
let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

func icon(pixels: Int) -> CGImage {
    let canvas = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                           bytesPerRow: pixels * 4, space: colorSpace,
                           bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let scale = CGFloat(pixels) / 1024
    canvas.scaleBy(x: scale, y: scale)
    let frame = CGRect(x: 76, y: 76, width: 872, height: 872)
    let shape = CGPath(roundedRect: frame, cornerWidth: 201, cornerHeight: 201, transform: nil)

    canvas.saveGState()
    canvas.setShadow(offset: CGSize(width: 0, height: -12), blur: 28,
                     color: CGColor(gray: 0, alpha: 0.23))
    canvas.setFillColor(CGColor(red: 0.04, green: 0.10, blue: 0.18, alpha: 1))
    canvas.addPath(shape)
    canvas.fillPath()
    canvas.restoreGState()

    canvas.saveGState()
    canvas.addPath(shape)
    canvas.clip()
    let gradient = CGGradient(colorsSpace: colorSpace, colors: [
        CGColor(red: 0.03, green: 0.11, blue: 0.18, alpha: 1),
        CGColor(red: 0.10, green: 0.29, blue: 0.37, alpha: 1)
    ] as CFArray, locations: [0, 1])!
    canvas.drawLinearGradient(gradient, start: CGPoint(x: 180, y: 120), end: CGPoint(x: 910, y: 930),
                              options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    canvas.restoreGState()

    let points: [(CGFloat, CGFloat)] = [
        (230, 490), (360, 490), (451, 655), (537, 365), (618, 530), (794, 530)
    ]
    canvas.setLineCap(.round)
    canvas.setLineJoin(.round)
    canvas.setLineWidth(64)
    canvas.setStrokeColor(CGColor(red: 0.40, green: 0.95, blue: 0.83, alpha: 1))
    canvas.move(to: CGPoint(x: points[0].0, y: points[0].1))
    for (x, y) in points.dropFirst() {
        canvas.addLine(to: CGPoint(x: x, y: y))
    }
    canvas.strokePath()
    return canvas.makeImage()!
}

let data = NSMutableData()
let destination = CGImageDestinationCreateWithData(data, UTType.icns.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(destination, icon(pixels: 512), nil)
precondition(CGImageDestinationFinalize(destination))
try (data as Data).write(to: output)
