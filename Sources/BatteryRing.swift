import AppKit
import SwiftUI

/// An earbuds glyph inside a ring that fills with the earbuds' battery level.
struct BatteryRing: View {
    let level: Int?
    var charging = false
    var size: CGFloat = 32
    var lineWidth: CGFloat = 2.5

    var body: some View {
        ZStack {
            Circle().stroke(.quaternary, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: CGFloat(level ?? 0) / 100)
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Image(systemName: "airpodspro")
                .font(.system(size: size * 0.42, weight: .medium))
        }
        .frame(width: size, height: size)
        .animation(.snappy, value: level)
        .accessibilityElement()
        .accessibilityLabel(level.map { "Earbuds battery \($0) percent" } ?? "Earbuds battery unavailable")
    }

    private var color: Color {
        guard let level else { return .clear }
        if charging { return .green }
        return level <= 20 ? .red : .accentColor
    }
}

/// Menu bar version: a custom two-earbud silhouette inspired by the OnePlus Buds 4,
/// drawn as a template image so macOS adapts it to light/dark menu bars.
enum MenuBarIcon {
    static func image(level: Int?, connected: Bool) -> NSImage {
        let size = NSSize(width: 20, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            let diameter: CGFloat = 16.5
            let ringRect = NSRect(x: (rect.width - diameter) / 2, y: (rect.height - diameter) / 2,
                                  width: diameter, height: diameter).insetBy(dx: 0.9, dy: 0.9)
            let center = NSPoint(x: ringRect.midX, y: ringRect.midY)
            let radius = ringRect.width / 2

            // Battery track and charge arc remain useful at a glance.
            NSColor.black.withAlphaComponent(connected ? 0.28 : 0.2).setStroke()
            let track = NSBezierPath(ovalIn: ringRect)
            track.lineWidth = 1.5
            track.stroke()

            if connected, let level, level > 0 {
                let arc = NSBezierPath()
                arc.appendArc(withCenter: center, radius: radius, startAngle: 90,
                              endAngle: 90 - 360 * CGFloat(min(level, 100)) / 100, clockwise: true)
                arc.lineWidth = 1.7
                arc.lineCapStyle = .round
                NSColor.black.setStroke()
                arc.stroke()
            }

            // Two compact, mirrored earbud silhouettes: rounded acoustic housings
            // with long stems, based on the supplied Buds 4 product reference.
            let opacity: CGFloat = connected ? 1.0 : 0.45
            NSColor.black.withAlphaComponent(opacity).setFill()

            func drawEarbud(x: CGFloat, tilt: CGFloat) {
                NSGraphicsContext.saveGraphicsState()
                let transform = NSAffineTransform()
                transform.translateX(by: x, yBy: 9.0)
                transform.rotate(byDegrees: tilt)
                transform.concat()

                // Stem.
                let stem = NSBezierPath(roundedRect: NSRect(x: -1.25, y: -7.4, width: 2.5, height: 8.8),
                                        xRadius: 1.2, yRadius: 1.2)
                // Rounded outer housing.
                let head = NSBezierPath(ovalIn: NSRect(x: -3.0, y: -0.2, width: 6.0, height: 6.6))
                stem.append(head)
                stem.fill()

                NSGraphicsContext.restoreGraphicsState()
            }

            drawEarbud(x: 7.0, tilt: -9)
            drawEarbud(x: 13.0, tilt: 9)

            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = level.map { "BudsBar, battery \($0)%" } ?? "BudsBar"
        return image
    }
}
