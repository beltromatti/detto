import AppKit
import CoreGraphics

let destination = CommandLine.arguments[1]
let heights: [CGFloat] = [100, 214, 398, 268, 168]

for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let image = NSImage(size: NSSize(width: pixels, height: pixels), flipped: false) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let factor = CGFloat(pixels) / 1024
            context.scaleBy(x: factor, y: factor)
            let shape = CGPath(roundedRect: CGRect(x: 86, y: 86, width: 852, height: 852),
                               cornerWidth: 207, cornerHeight: 207, transform: nil)
            context.setShadow(offset: CGSize(width: 0, height: -19), blur: 32, color: NSColor.black.withAlphaComponent(0.27).cgColor)
            context.setFillColor(NSColor(red: 0.06, green: 0.26, blue: 0.21, alpha: 1).cgColor)
            context.addPath(shape)
            context.fillPath()
            context.setShadow(offset: .zero, blur: 0, color: nil)
            context.addPath(shape)
            context.clip()
            let palette = [
                NSColor(red: 0.06, green: 0.22, blue: 0.19, alpha: 1).cgColor,
                NSColor(red: 0.18, green: 0.51, blue: 0.42, alpha: 1).cgColor
            ] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: palette, locations: [0, 1]) {
                context.drawLinearGradient(gradient, start: CGPoint(x: 140, y: 120), end: CGPoint(x: 860, y: 902),
                                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            }
            context.setLineCap(.round)
            context.setLineWidth(32)
            context.setStrokeColor(NSColor(red: 0.80, green: 1, blue: 0.89, alpha: 1).cgColor)
            for (index, height) in heights.enumerated() {
                let x = 512 + CGFloat(index - 2) * 90
                context.move(to: CGPoint(x: x, y: 512 - height / 2))
                context.addLine(to: CGPoint(x: x, y: 512 + height / 2))
            }
            context.strokePath()
            return true
        }
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { fatalError("Could not render the app icon") }
        let suffix = scale == 2 ? "@2x" : ""
        try png.write(to: URL(fileURLWithPath: "\(destination)/icon_\(size)x\(size)\(suffix).png"))
    }
}
