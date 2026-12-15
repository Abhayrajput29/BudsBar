import Foundation

/// Physical presence of an individual earbud relative to its charging case.
enum EarbudPresenceState: String, Equatable {
    case outOfCase = "Out of case"
    case inCase = "In case"
    case unknown = "Unknown"
    case disconnected = "Disconnected"

    var isAvailable: Bool { self == .outOfCase }
}

/// Finer wear detail when reported by the device protocol.
enum EarbudWearDetail: String, Equatable {
    case inEar = "In ear"
    case outOfEar = "Out of ear"
    case inCaseOpen = "In case (lid open)"
    case inCaseClosed = "In case (lid closed)"
    case unknown = "Unknown"
}

/// Charging case presence/lid state when exposed by the hardware.
enum ChargingCaseState: String, Equatable {
    case connected = "Connected"
    case disconnected = "Disconnected"
    case unknown = "Unknown"
}

/// Overall availability across left and right earbuds.
enum OverallEarbudsState: String, Equatable {
    case bothAvailable = "Both available"
    case leftOnly = "Left only"
    case rightOnly = "Right only"
    case bothInCase = "Both in case"
    case unknown = "Unknown"
}

/// Snapshot of individual and overall earbud availability consumed by the UI and controller.
struct EarbudPresenceSnapshot: Equatable {
    var left: EarbudPresenceState = .disconnected
    var right: EarbudPresenceState = .disconnected
    var leftDetail: EarbudWearDetail = .unknown
    var rightDetail: EarbudWearDetail = .unknown
    var chargingCase: ChargingCaseState = .unknown
    var overall: OverallEarbudsState = .unknown

    /// True when at least one earbud is active (or presence is not yet known on a connected link).
    var hasActiveBud: Bool {
        overall != .bothInCase && (left != .disconnected || right != .disconnected)
    }

    static let disconnected = EarbudPresenceSnapshot(
        left: .disconnected,
        right: .disconnected,
        leftDetail: .unknown,
        rightDetail: .unknown,
        chargingCase: .disconnected,
        overall: .unknown
    )
}

/// Modular decoder boundary so other manufacturers can provide their own presence decoding.
protocol EarbudPresenceDecoder {
    static func decodeWearPayload(_ payload: [UInt8]) -> EarbudPresenceReading?
}

struct EarbudPresenceReading: Equatable {
    var left: (state: EarbudPresenceState, detail: EarbudWearDetail)?
    var right: (state: EarbudPresenceState, detail: EarbudWearDetail)?
    var chargingCase: ChargingCaseState?

    static func == (lhs: EarbudPresenceReading, rhs: EarbudPresenceReading) -> Bool {
        lhs.left?.state == rhs.left?.state &&
        lhs.left?.detail == rhs.left?.detail &&
        lhs.right?.state == rhs.right?.state &&
        lhs.right?.detail == rhs.right?.detail &&
        lhs.chargingCase == rhs.chargingCase
    }
}

/// Decodes HeyMelody wearStatus (`0x0109`) and push (`0x0204` type `0x02`) payloads.
/// Observed on OnePlus Buds 4:
///   - `0x00`: offline / in closed case (also `0x00` for case `id=3` when lid closed)
///   - `0x04`: in case with lid open (also `0x04` for case `id=3` when lid open)
///   - `0x01`, `0x05`: out of case, out of ear
///   - `0x03`, `0x07`: out of case, in ear
enum HeyMelodyPresenceDecoder: EarbudPresenceDecoder {
    static func decodeWearPayload(_ payload: [UInt8]) -> EarbudPresenceReading? {
        guard payload.count >= 2 else { return nil }
        let count = Int(payload[1])
        var i = 2
        var reading = EarbudPresenceReading()
        var decodedAny = false

        for _ in 0..<count where i + 1 < payload.count {
            let id = payload[i]
            let raw = payload[i + 1]
            i += 2

            switch id {
            case 1:
                reading.left = decodeBud(raw)
                decodedAny = true
            case 2:
                reading.right = decodeBud(raw)
                decodedAny = true
            case 3:
                reading.chargingCase = raw == 0 ? .disconnected : .connected
                decodedAny = true
            default:
                break
            }
        }

        return decodedAny ? reading : nil
    }

    private static func decodeBud(_ raw: UInt8) -> (EarbudPresenceState, EarbudWearDetail) {
        switch raw {
        case 0x00:
            return (.inCase, .inCaseClosed)
        case 0x04:
            return (.inCase, .inCaseOpen)
        case 0x01, 0x05:
            return (.outOfCase, .outOfEar)
        case 0x03, 0x07:
            return (.outOfCase, .inEar)
        default:
            // Bit 0..1 encode wear/out-of-case status across HeyMelody generations; bit 2 indicates active link.
            if (raw & 0x03) != 0 {
                return (.outOfCase, (raw & 0x02) != 0 ? .inEar : .outOfEar)
            }
            return (.inCase, .inCaseOpen)
        }
    }
}

/// Debounces noisy in-case transitions and computes a consistent `EarbudPresenceSnapshot`.
/// Transitions to `.outOfCase` apply immediately so removing a bud restores controls without lag;
/// transitions into `.inCase` are debounced briefly to absorb transient lid/sensor bounces.
final class EarbudPresenceStateMachine {
    private(set) var snapshot: EarbudPresenceSnapshot = .disconnected
    private var isConnected = false
    private var lastReading: EarbudPresenceReading?
    private var pendingInCaseWork: [Int: DispatchWorkItem] = [:]
    private let inCaseDebounce: TimeInterval
    private let onChange: (EarbudPresenceSnapshot) -> Void

    init(inCaseDebounce: TimeInterval = 0.35, onChange: @escaping (EarbudPresenceSnapshot) -> Void) {
        self.inCaseDebounce = inCaseDebounce
        self.onChange = onChange
    }

    func setConnected(_ connected: Bool) {
        guard connected != isConnected else { return }
        isConnected = connected
        cancelPending()
        lastReading = nil
        if connected {
            snapshot = EarbudPresenceSnapshot(
                left: .unknown,
                right: .unknown,
                leftDetail: .unknown,
                rightDetail: .unknown,
                chargingCase: .unknown,
                overall: .unknown
            )
        } else {
            snapshot = .disconnected
        }
        onChange(snapshot)
    }

    func reset() {
        cancelPending()
        lastReading = nil
        snapshot = isConnected
            ? EarbudPresenceSnapshot(left: .unknown, right: .unknown, leftDetail: .unknown, rightDetail: .unknown, chargingCase: .unknown, overall: .unknown)
            : .disconnected
        onChange(snapshot)
    }

    func process(reading: EarbudPresenceReading) {
        guard isConnected else { return }
        if reading == lastReading { return }
        lastReading = reading

        var next = snapshot
        var changed = false

        if let left = reading.left {
            changed = applySide(id: 1, target: left, currentState: &next.left, currentDetail: &next.leftDetail) || changed
        }
        if let right = reading.right {
            changed = applySide(id: 2, target: right, currentState: &next.right, currentDetail: &next.rightDetail) || changed
        }
        if let caseState = reading.chargingCase, caseState != next.chargingCase {
            next.chargingCase = caseState
            changed = true
        }

        if changed {
            next.overall = Self.computeOverall(left: next.left, right: next.right)
            if next != snapshot {
                snapshot = next
                onChange(snapshot)
            }
        }
    }

    private func applySide(
        id: Int,
        target: (state: EarbudPresenceState, detail: EarbudWearDetail),
        currentState: inout EarbudPresenceState,
        currentDetail: inout EarbudWearDetail
    ) -> Bool {
        if target.state == .outOfCase || inCaseDebounce <= 0 {
            pendingInCaseWork[id]?.cancel()
            pendingInCaseWork[id] = nil
            let diff = currentState != target.state || currentDetail != target.detail
            currentState = target.state
            currentDetail = target.detail
            return diff
        }

        // Already inCase: update detail (e.g. lid open -> closed) immediately without flickering state.
        if currentState == .inCase {
            pendingInCaseWork[id]?.cancel()
            pendingInCaseWork[id] = nil
            let diff = currentDetail != target.detail
            currentDetail = target.detail
            return diff
        }

        // Transitioning from outOfCase/unknown into inCase: debounce to avoid noisy flickers.
        pendingInCaseWork[id]?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isConnected else { return }
            self.pendingInCaseWork[id] = nil
            var updated = self.snapshot
            if id == 1 {
                updated.left = target.state
                updated.leftDetail = target.detail
            } else {
                updated.right = target.state
                updated.rightDetail = target.detail
            }
            updated.overall = Self.computeOverall(left: updated.left, right: updated.right)
            if updated != self.snapshot {
                self.snapshot = updated
                self.onChange(updated)
            }
        }
        pendingInCaseWork[id] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + inCaseDebounce, execute: work)
        return false
    }

    private func cancelPending() {
        pendingInCaseWork.values.forEach { $0.cancel() }
        pendingInCaseWork.removeAll()
    }

    static func computeOverall(left: EarbudPresenceState, right: EarbudPresenceState) -> OverallEarbudsState {
        switch (left, right) {
        case (.outOfCase, .outOfCase):
            return .bothAvailable
        case (.outOfCase, .inCase), (.outOfCase, .disconnected):
            return .leftOnly
        case (.inCase, .outOfCase), (.disconnected, .outOfCase):
            return .rightOnly
        case (.inCase, .inCase):
            return .bothInCase
        default:
            return .unknown
        }
    }
}
