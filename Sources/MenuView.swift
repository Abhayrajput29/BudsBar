import SwiftUI

struct MenuView: View {
    @ObservedObject var buds: BudsController
    @ObservedObject private var model = AppModel.shared
    @Environment(\.openWindow) private var openWindow
    /// The expanded controls are deliberately transient. A fresh popover always starts with the
    /// concise, AirPods-style overview instead of restoring an old editing session.
    @StateObject private var popover = PopoverState()

    var body: some View {
        // Do not put the whole interactive popover in GlassEffectContainer. On newer macOS
        // releases it can retain a glass hit-test region after its contents resize, which made
        // the overflow control intermittently unclickable. Individual controls still use glass.
        VStack(spacing: 10) {
            header
                .zIndex(2) // always remains above the expanding quick-actions card
            if popover.showQuickActions {
                quickActions
                    .zIndex(1)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            if buds.link == .connected {
                if buds.presence.overall == .bothInCase {
                    inCaseBanner
                    batteries
                } else {
                    // Only what this model has: no noise control at all on buds without ANC.
                    if buds.supports(.noiseControl) {
                        modes
                        if buds.mode == .anc, !buds.availableLevels.isEmpty {
                            levels.transition(.blurReplace)
                        }
                    }
                    // Own stack with no spacing: the gap above the panel is part of the panel, so a
                    // folded panel leaves no extra space under the battery row.
                    VStack(spacing: 0) {
                        batteries
                        Collapsible(expanded: popover.moreExpanded && buds.hasMoreControls) {
                            MoreControls(buds: buds, onControlApplied: collapseMore).padding(.top, 10)
                        }
                    }
                }
            } else {
                disconnected
            }
        }
        .padding(12)
        .frame(width: 256)
        .animation(.spring(response: 0.42, dampingFraction: 0.74), value: buds.mode)
        .animation(.snappy(duration: 0.22), value: buds.link)
        .animation(.snappy(duration: 0.22), value: buds.presence.overall)
        .animation(.spring(response: 0.38, dampingFraction: 0.82), value: popover.moreExpanded)
        .onChange(of: buds.presence.overall) { _, overall in
            if overall == .bothInCase { popover.moreExpanded = false }
        }
        .onDisappear { popover.moreExpanded = false }
    }

    /// The down arrow that reveals equalizer, low latency, find my earbuds and gestures.
    /// Round chevron beside the ••• button, the same size, that folds the More panel open and shut.
    private var moreToggle: some View {
        Button {
            popover.moreExpanded.toggle()
        } label: {
            Image(systemName: "chevron.down")
                .font(.system(size: 9, weight: .bold))
                .rotationEffect(.degrees(popover.moreExpanded ? 180 : 0))
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 24)
                .circleGlass(interactive: true)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(popover.moreExpanded ? "Fewer controls" : "Equalizer, low latency, find earbuds and gestures")
        .accessibilityLabel(popover.moreExpanded ? "Show fewer controls" : "Show more controls")
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            BatteryRing(level: buds.link == .connected ? buds.budsBattery : nil,
                        charging: buds.presence.overall == .bothInCase
                            ? (buds.left?.charging == true || buds.right?.charging == true)
                            : ((buds.presence.left != .inCase && buds.left?.charging == true)
                                || (buds.presence.right != .inCase && buds.right?.charging == true)),
                        size: 34)
            VStack(alignment: .leading, spacing: 0) {
                Text(buds.deviceName).font(.subheadline.weight(.semibold)).lineLimit(1)
                    .minimumScaleFactor(0.85)  // long custom Bluetooth names
                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .contentTransition(.opacity)
            }
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                if buds.link == .connected, buds.hasMoreControls { moreToggle }
                menu
            }
        }
    }

    /// A direct panel instead of a nested `Menu`: nested AppKit menus in a MenuBarExtra window
    /// can fail to receive the initial click, while this is an ordinary, generously sized button.
    private var menu: some View {
        Button {
            withAnimation(.snappy(duration: 0.18)) { popover.showQuickActions.toggle() }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 24, height: 24)
                .circleGlass(interactive: true)
        }
        .buttonStyle(.plain)
        .frame(width: 32, height: 32)
        .contentShape(Circle())
        .accessibilityLabel("Quick actions")
        .help("Quick actions")
    }

    private var quickActions: some View {
        VStack(spacing: 4) {
            QuickActionButton(title: "Settings…", symbol: "gearshape") { openSettings() }
            QuickActionButton(title: "Set Mode Shortcuts…", symbol: "keyboard") { openSettings(tab: "shortcuts") }
            Toggle(isOn: Binding(get: { model.launchAtLogin }, set: { model.launchAtLogin = $0 })) {
                Label("Launch at Login", systemImage: "power")
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            QuickActionButton(title: "Restart Bluetooth Connection", symbol: "arrow.clockwise") {
                buds.reconnect()
                popover.showQuickActions = false
            }
            Divider().padding(.horizontal, 4)
            QuickActionButton(title: "Done", symbol: "checkmark") { popover.showQuickActions = false }
            QuickActionButton(title: "Quit BudsBar", symbol: "xmark.circle") { NSApp.terminate(nil) }
        }
        .padding(6)
        .roundedRectGlass(cornerRadius: 14)
    }

    private var subtitle: String {
        switch buds.link {
        case .connected:
            if buds.presence.overall == .bothInCase {
                return buds.caseBattery.map { "Case \($0.level)% · In case" } ?? "In case"
            }
            // Short form ("ANC · Max"): the header shares its row with two buttons, and
            // "Noise Cancellation" doesn't fit there.
            var status = buds.mode?.shortTitle ?? "Connected"
            if buds.mode == .anc, let level = buds.level { status += " · \(level.title)" }
            if buds.presence.overall == .leftOnly { status = "L only · \(status)" }
            if buds.presence.overall == .rightOnly { status = "R only · \(status)" }
            return buds.budsBattery.map { "\($0)% · \(status)" } ?? status
        case .connecting: return "Connecting…"
        case .searching: return "Not connected"
        }
    }

    // MARK: Modes and levels — lens-style segmented controls (see LiquidSegmented)

    private var modes: some View {
        LiquidSegmented(items: buds.availableModes, selection: buds.mode,
                        onSelect: { buds.setMode($0) }) { mode, selected in
            HStack(spacing: 5) {
                Image(systemName: mode.symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .symbolEffect(.bounce, value: selected)
                if selected {
                    Text(mode.shortTitle)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .fixedSize()
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
            }
            .foregroundStyle(selected ? Color.primary : Color.secondary)
            .help(mode.title)
            .accessibilityLabel(mode.title)
        } widthFor: { _, selected in selected ? nil : 40 }
    }

    private var levels: some View {
        LiquidSegmented(items: buds.availableLevels, selection: buds.level, height: 22,
                        onSelect: { buds.setMode(.anc, level: $0) }, label: { level, selected in
            Text(level.title)
                .font(.caption2.weight(selected ? .semibold : .medium))
                .foregroundStyle(selected ? Color.primary : Color.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)  // five levels (with Adaptive) are a tight fit
        }, fitToLabels: true)
    }

    // MARK: Battery — one compact line

    private var batteries: some View {
        HStack(spacing: 0) {
            BatteryLabel(label: "L", symbol: "airpod.left", battery: buds.left,
                         cachedBattery: buds.cachedLeftBattery, presence: buds.presence.left)
            Spacer(minLength: 0)
            BatteryLabel(label: "R", symbol: "airpod.right", battery: buds.right,
                         cachedBattery: buds.cachedRightBattery, presence: buds.presence.right)
            Spacer(minLength: 0)
            BatteryLabel(label: "Case", symbol: "airpods.chargingcase", battery: buds.caseBattery,
                         cachedBattery: nil, presence: .unknown)
        }
        .padding(.horizontal, 6)
    }

    private var inCaseBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "airpods.chargingcase")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text("Earbuds in charging case")
                    .font(.caption.weight(.semibold))
                Text("Controls paused until removed")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .roundedRectGlass(cornerRadius: 14)
    }

    // MARK: Disconnected

    private var disconnected: some View {
        HStack(spacing: 8) {
            if buds.link == .connecting { ProgressView().controlSize(.small) }
            Text(buds.link == .connecting ? "Connecting…" : "Buds not connected to this Mac")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            if buds.link != .connecting {
                Button("Retry") { buds.reconnect() }
                    .buttonStyle(.glass)
                    .controlSize(.small)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .roundedRectGlass(cornerRadius: 14)
    }

    private func openSettings(tab: String = "general") {
        popover.showQuickActions = false
        openWindow(id: "settings")
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .budsBarShowSettingsTab, object: tab)
        }
        bringSettingsToFront()
    }

    private func collapseMore() {
        guard popover.moreExpanded else { return }
        withAnimation(.spring(response: 0.32, dampingFraction: 0.84)) { popover.moreExpanded = false }
    }

    private func bringSettingsToFront() {
        let focus = {
            NSApp.activate(ignoringOtherApps: true)
            for window in NSApp.windows where window.title.contains("Settings") || window.identifier?.rawValue.contains("settings") == true {
                window.makeKeyAndOrderFront(nil)
                window.orderFrontRegardless()
            }
        }
        focus()
        DispatchQueue.main.async(execute: focus)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: focus)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: focus)
    }
}

private struct BatteryLabel: View {
    let label: String
    let symbol: String
    let battery: BudsController.Battery?
    var cachedBattery: BudsController.Battery? = nil
    var presence: EarbudPresenceState = .unknown

    var body: some View {
        HStack(spacing: 3) {
            Text(label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            Image(systemName: symbol).font(.system(size: 10)).foregroundStyle(.secondary)
            if battery?.charging == true {
                Image(systemName: "bolt.fill").font(.system(size: 8)).foregroundStyle(.green)
            }
            if presence == .inCase {
                if let battery {
                    Text("\(battery.level)%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                } else {
                    Text("In case")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text(battery.map { "\($0.level)%" } ?? "—")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(battery.map { $0.level <= 20 && !$0.charging } == true ? .red : .primary)
            }
        }
        .help(helpText)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var helpText: String {
        if presence == .inCase {
            if let battery { return "\(label) earbud in case (\(battery.level)%)" }
            if let cachedBattery { return "\(label) earbud in case (last known: \(cachedBattery.level)%)" }
            return "\(label) earbud in case"
        }
        return battery.map { "\(label): \($0.level)%" } ?? "\(label): unavailable"
    }

    private var accessibilityText: String {
        if presence == .inCase {
            if let battery { return "\(label) earbud in case, battery \(battery.level) percent" }
            if let cachedBattery { return "\(label) earbud in case, last known battery \(cachedBattery.level) percent" }
            return "\(label) earbud in case"
        }
        return "\(label) battery \(battery.map { "\($0.level) percent" } ?? "unavailable")"
    }
}

/// Folds its content open and shut under the toggle, like a disclosure: the height animates
/// between 0 and the content's natural height, clipped at the bottom edge.
private struct Collapsible<Content: View>: View {
    let expanded: Bool
    @ViewBuilder let content: () -> Content
    @StateObject private var size = MeasuredHeight()

    var body: some View {
        content()
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { size.height = $0 }
            .opacity(expanded ? 1 : 0)
            .frame(height: expanded ? size.height : 0, alignment: .top)
            .clipped()
            .allowsHitTesting(expanded)
            .accessibilityHidden(!expanded)
    }
}

private final class MeasuredHeight: ObservableObject {
    @Published var height: CGFloat = 0
}

private final class PopoverState: ObservableObject {
    @Published var moreExpanded = false
    @Published var showQuickActions = false
}

private struct QuickActionButton: View {
    let title: String
    let symbol: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.caption)
                .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 8)
        .background(Color.primary.opacity(0.001), in: RoundedRectangle(cornerRadius: 7))
    }
}
