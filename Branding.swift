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

    /// Crisp monochrome template icon for the macOS menu bar, traced from the
    /// stopwatch glyph: dial, hands, and the two "wings" above the dial.
    static func statusBarImage() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: true) { _ in
            NSColor.black.setStroke()
            NSColor.black.setFill()

            let dial = NSBezierPath(ovalIn: NSRect(x: 3, y: 4.4, width: 12, height: 12))
            dial.lineWidth = 1.5
            dial.stroke()

            let hands = NSBezierPath()
            hands.lineWidth = 1.5
            hands.lineCapStyle = .round
            hands.lineJoinStyle = .round
            hands.move(to: NSPoint(x: 9, y: 10.4))
            hands.line(to: NSPoint(x: 9, y: 7))
            hands.move(to: NSPoint(x: 9, y: 10.4))
            hands.line(to: NSPoint(x: 11.4, y: 11.9))
            hands.stroke()

            let leftWing = NSBezierPath()
            leftWing.move(to: NSPoint(x: 9, y: 4.4))
            leftWing.curve(to: NSPoint(x: 5.7, y: 3),
                           controlPoint1: NSPoint(x: 8.3, y: 3),
                           controlPoint2: NSPoint(x: 7, y: 2.5))
            leftWing.curve(to: NSPoint(x: 9, y: 4.4),
                           controlPoint1: NSPoint(x: 6.3, y: 4.2),
                           controlPoint2: NSPoint(x: 7.6, y: 4.7))
            leftWing.close()
            leftWing.fill()

            let rightWing = NSBezierPath()
            rightWing.move(to: NSPoint(x: 9, y: 4.4))
            rightWing.curve(to: NSPoint(x: 11.4, y: 2.2),
                            controlPoint1: NSPoint(x: 9.3, y: 3.2),
                            controlPoint2: NSPoint(x: 10.2, y: 2.4))
            rightWing.curve(to: NSPoint(x: 9, y: 4.4),
                            controlPoint1: NSPoint(x: 11.4, y: 3.4),
                            controlPoint2: NSPoint(x: 10.5, y: 4.2))
            rightWing.close()
            rightWing.fill()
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
