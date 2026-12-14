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

/// Menu-bar artwork intentionally uses the native AirPods symbol rather than a brand-specific
/// drawing. It reads correctly at status-item size and remains an original BudsBar status item,
/// not an imitation of a system-owned connection indicator.
enum MenuBarIcon {
    static func image(level: Int?, connected: Bool) -> NSImage {
        let configuration = NSImage.SymbolConfiguration(pointSize: 16, weight: .regular)
        let image = NSImage(systemSymbolName: "airpodspro", accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration) ?? NSImage()
        image.isTemplate = true
        let connection = connected ? "connected" : "not connected"
        image.accessibilityDescription = level.map { "BudsBar, \(connection), battery \($0)%" }
            ?? "BudsBar, \(connection)"
        return image
    }
}
