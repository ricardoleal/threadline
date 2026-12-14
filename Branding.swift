import AppKit
import SwiftUI

enum Brand {
    static let name = "Threadline"
    static let tagline = "Never lose your thread."
    static let summary = "Local-first macOS menu-bar timer for Jira issues and weekly project timesheets."
    static let repositoryURL = URL(string: "https://github.com/ricardoleal/threadline")!
    static let repositoryLabel = "github.com/ricardoleal/threadline"

    static let threadBlue = Color(red: 0x4C / 255.0, green: 0x9A / 255.0, blue: 0xFF / 255.0)
    static let amberBead = Color(red: 0xF5 / 255.0, green: 0xA5 / 255.0, blue: 0x24 / 255.0)

    static var versionString: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "Version \(short) (\(build))"
    }

    /// Crisp monochrome template icon for the macOS menu bar derived from images/logo.svg.
    static func statusBarImage() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: true) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let stroke = NSColor.black.cgColor
            ctx.setStrokeColor(stroke)
            ctx.setFillColor(stroke)
            ctx.setLineCap(.round)

            // Left and right thread stems + anchor rings
            ctx.setLineWidth(1.5)
            ctx.strokeEllipse(in: CGRect(x: 1.0, y: 7.4, width: 3.2, height: 3.2))
            ctx.strokeEllipse(in: CGRect(x: 13.8, y: 7.4, width: 3.2, height: 3.2))

            ctx.move(to: CGPoint(x: 4.2, y: 9.0))
            ctx.addLine(to: CGPoint(x: 5.5, y: 9.0))
            ctx.move(to: CGPoint(x: 12.5, y: 9.0))
            ctx.addLine(to: CGPoint(x: 13.8, y: 9.0))
            ctx.strokePath()

            // Faint full ring track
            ctx.saveGState()
            ctx.setAlpha(0.32)
            ctx.setLineWidth(1.8)
            ctx.strokeEllipse(in: CGRect(x: 4.9, y: 4.9, width: 8.2, height: 8.2))
            ctx.restoreGState()

            // Active progress arc (12 o'clock clockwise to ~8:20, matching images/logo.svg)
            ctx.setLineWidth(1.9)
            ctx.addArc(center: CGPoint(x: 9.0, y: 9.0), radius: 4.1,
                       startAngle: -.pi / 2, endAngle: .pi * 0.88, clockwise: false)
            ctx.strokePath()

            // Cursor bead on arc tip
            let tipAngle = CGFloat.pi * 0.88
            let tipX = 9.0 + 4.1 * cos(tipAngle)
            let tipY = 9.0 + 4.1 * sin(tipAngle)
            ctx.fillEllipse(in: CGRect(x: tipX - 1.35, y: tipY - 1.35, width: 2.7, height: 2.7))

            // Three subtle center thread dots
            for dotX in [7.4, 9.0, 10.6] {
                ctx.fillEllipse(in: CGRect(x: dotX - 0.55, y: 9.0 - 0.55, width: 1.1, height: 1.1))
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = name
        return image
    }

    @MainActor
    private static var cachedAppIcon: NSImage?

    /// Full-color Retina app icon for Dock and Command-Tab when Reports is open.
    @MainActor
    static func appIconImage() -> NSImage {
        if let cachedAppIcon { return cachedAppIcon }
        let renderer = ImageRenderer(content: ThreadlineLogoView(size: 512))
        renderer.scale = 2.0
        let image: NSImage
        if let nsImage = renderer.nsImage {
            nsImage.size = NSSize(width: 512, height: 512)
            image = nsImage
        } else {
            image = NSImage(size: NSSize(width: 512, height: 512))
        }
        cachedAppIcon = image
        return image
    }
}

/// Vector rendering of `images/logo.svg` for About view and icon rendering.
struct ThreadlineLogoView: View {
    var size: CGFloat = 72

    var body: some View {
        Canvas { context, canvasSize in
            let s = min(canvasSize.width, canvasSize.height) / 1024.0
            func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * s, y: y * s) }
            func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
                CGRect(x: x * s, y: y * s, width: w * s, height: h * s)
            }

            let tileRect = rect(100, 100, 824, 824)
            let tilePath = Path(roundedRect: tileRect, cornerRadius: 188 * s, style: .continuous)

            context.drawLayer { shadowLayer in
                shadowLayer.addFilter(.shadow(color: .black.opacity(0.35), radius: 18 * s, x: 0, y: 14 * s))
                shadowLayer.fill(
                    tilePath,
                    with: .linearGradient(
                        Gradient(colors: [
                            Color(red: 0x20 / 255.0, green: 0x2A / 255.0, blue: 0x3C / 255.0),
                            Color(red: 0x0E / 255.0, green: 0x12 / 255.0, blue: 0x19 / 255.0)
                        ]),
                        startPoint: pt(512, 100),
                        endPoint: pt(512, 924)
                    )
                )
            }

            let borderPath = Path(roundedRect: rect(101, 101, 822, 822), cornerRadius: 187 * s, style: .continuous)
            context.stroke(borderPath, with: .color(.white.opacity(0.10)), lineWidth: 2 * s)

            let blue = Brand.threadBlue
            let darkCenter = Color(red: 0x14 / 255.0, green: 0x1A / 255.0, blue: 0x26 / 255.0)
            let slateTrack = Color(red: 0x2B / 255.0, green: 0x34 / 255.0, blue: 0x47 / 255.0)

            var thread = Path()
            thread.move(to: pt(210, 512))
            thread.addLine(to: pt(814, 512))
            context.stroke(thread, with: .color(blue), style: StrokeStyle(lineWidth: 44 * s, lineCap: .round))

            for cx in [CGFloat(210), CGFloat(814)] {
                let node = Path(ellipseIn: rect(cx - 30, 512 - 30, 60, 60))
                context.fill(node, with: .color(darkCenter))
                context.stroke(node, with: .color(blue), lineWidth: 18 * s)
            }

            context.fill(Path(ellipseIn: rect(512 - 216, 512 - 216, 432, 432)), with: .color(darkCenter))
            context.stroke(Path(ellipseIn: rect(512 - 190, 512 - 190, 380, 380)),
                           with: .color(slateTrack), lineWidth: 52 * s)

            // Arc from (512, 322) [-90°] clockwise to (331.3, 570.7) [~161.9°]
            let endAngle = atan2(570.7 - 512.0, 331.3 - 512.0)
            var arc = Path()
            arc.addArc(center: pt(512, 512), radius: 190 * s,
                       startAngle: .radians(-.pi / 2), endAngle: .radians(endAngle), clockwise: false)
            context.stroke(arc, with: .color(blue), style: StrokeStyle(lineWidth: 52 * s, lineCap: .round))

            context.fill(Path(ellipseIn: rect(331.3 - 34, 570.7 - 34, 68, 68)),
                         with: .color(Brand.amberBead))

            // Dashed inner thread dots (x = 386..638, step 47)
            var x: CGFloat = 386
            while x <= 638 {
                context.fill(Path(ellipseIn: rect(x - 11, 512 - 11, 22, 22)),
                             with: .color(blue.opacity(0.55)))
                x += 47
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel("Threadline logo")
    }
}
