import AppKit
import SwiftUI

/// The on-screen glass bezel shown when a shortcut switches mode, like the system volume HUD.
final class HUD {
    static let shared = HUD()

    private var panel: NSPanel?
    private var host: NSHostingView<HUDView>?
    private var hideWork: DispatchWorkItem?

    func show(mode: NoiseMode, level: ANCLevel?, deviceName: String) {
        let panel = self.panel ?? makePanel()
        self.panel = panel

        let view = HUDView(mode: mode, level: level, deviceName: deviceName)
        let host: NSHostingView<HUDView>
        if let existing = self.host {
            existing.rootView = view
            host = existing
        } else {
            let created = NSHostingView(rootView: view)
            created.sizingOptions = []
            self.host = created
            panel.contentView = created
            host = created
        }

        let size = host.fittingSize
        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let frame = screen.visibleFrame
            panel.setFrame(NSRect(x: frame.midX - size.width / 2, y: frame.minY + 120,
                                  width: size.width, height: size.height), display: true)
        }

        hideWork?.cancel()
        if !panel.isVisible {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
        }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            panel.animator().alphaValue = 1
        }

        let work = DispatchWorkItem { [weak panel] in
            guard let panel else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.3
                panel.animator().alphaValue = 0
            }, completionHandler: { panel.orderOut(nil) })
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4, execute: work)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        return panel
    }
}

private struct HUDView: View {
    let mode: NoiseMode
    let level: ANCLevel?
    let deviceName: String

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: mode.symbol)
                .font(.system(size: 24, weight: .medium))
                .frame(width: 44, height: 44)
                .tintedCircleGlass(mode == .off ? nil : .accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(mode.title).font(.headline)
                Text(level.map { "\($0.title) level" } ?? deviceName)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 24)
        .padding(.vertical, 12)
        .capsuleGlass()
        .padding(20)  // room for the glass edge highlight
    }
}
