import Foundation

func assertEqual<T: Equatable>(_ actual: T, _ expected: T, _ message: String, file: StaticString = #file, line: UInt = #line) {
    if actual != expected {
        fputs("FAIL [\(file):\(line)] \(message): expected \(expected), got \(actual)\n", stderr)
        exit(1)
    }
}

func assertTrue(_ cond: Bool, _ message: String, file: StaticString = #file, line: UInt = #line) {
    if !cond {
        fputs("FAIL [\(file):\(line)] \(message)\n", stderr)
        exit(1)
    }
}

func testDecoderWithRealOnePlusBuds4Payloads() {
    // Both buds in ear, case open: 00 03 01 07 02 07 03 04
    let bothInEar = HeyMelodyPresenceDecoder.decodeWearPayload([0x00, 0x03, 0x01, 0x07, 0x02, 0x07, 0x03, 0x04])
    assertEqual(bothInEar?.left?.state, .outOfCase, "left 0x07 should be outOfCase")
    assertEqual(bothInEar?.left?.detail, .inEar, "left 0x07 should be inEar")
    assertEqual(bothInEar?.right?.state, .outOfCase, "right 0x07 should be outOfCase")
    assertEqual(bothInEar?.chargingCase, .connected, "case 0x04 should be connected")

    // Left out of ear (0x05), right in closed case (0x00), case open (0x04)
    let leftOnly = HeyMelodyPresenceDecoder.decodeWearPayload([0x02, 0x03, 0x01, 0x05, 0x02, 0x00, 0x03, 0x04])
    assertEqual(leftOnly?.left?.state, .outOfCase, "left 0x05 should be outOfCase")
    assertEqual(leftOnly?.left?.detail, .outOfEar, "left 0x05 should be outOfEar")
    assertEqual(leftOnly?.right?.state, .inCase, "right 0x00 should be inCase")
    assertEqual(leftOnly?.right?.detail, .inCaseClosed, "right 0x00 should be inCaseClosed")
    assertEqual(leftOnly?.chargingCase, .connected, "case 0x04 should be connected")

    // Right placed in case with lid open (0x04)
    let rightInOpenCase = HeyMelodyPresenceDecoder.decodeWearPayload([0x02, 0x03, 0x01, 0x07, 0x02, 0x04, 0x03, 0x04])
    assertEqual(rightInOpenCase?.left?.state, .outOfCase, "left 0x07 should be outOfCase")
    assertEqual(rightInOpenCase?.right?.state, .inCase, "right 0x04 should be inCase")
    assertEqual(rightInOpenCase?.right?.detail, .inCaseOpen, "right 0x04 should be inCaseOpen")

    // Both in closed case: 02 03 01 00 02 00 03 00
    let bothClosed = HeyMelodyPresenceDecoder.decodeWearPayload([0x02, 0x03, 0x01, 0x00, 0x02, 0x00, 0x03, 0x00])
    assertEqual(bothClosed?.left?.state, .inCase, "left 0x00 should be inCase")
    assertEqual(bothClosed?.right?.state, .inCase, "right 0x00 should be inCase")
    assertEqual(bothClosed?.chargingCase, .disconnected, "case 0x00 should be disconnected")

    // Legacy Gadgetbridge codes (0, 1, 3)
    let legacy = HeyMelodyPresenceDecoder.decodeWearPayload([0x00, 0x02, 0x01, 0x01, 0x02, 0x03])
    assertEqual(legacy?.left?.state, .outOfCase, "legacy 0x01 should be outOfCase")
    assertEqual(legacy?.right?.state, .outOfCase, "legacy 0x03 should be outOfCase")
    assertEqual(legacy?.chargingCase, nil, "omitted case should be nil, not disconnected")

    // Malformed / empty payload
    assertEqual(HeyMelodyPresenceDecoder.decodeWearPayload([]), nil, "empty payload should return nil")
    assertEqual(HeyMelodyPresenceDecoder.decodeWearPayload([0x00, 0x01]), nil, "truncated payload should return nil")
}

func testStateMachineTransitions() {
    var transitions: [EarbudPresenceSnapshot] = []
    // Use 0 debounce for synchronous state-machine unit assertions, then test debounce separately.
    let sm = EarbudPresenceStateMachine(inCaseDebounce: 0) { transitions.append($0) }

    assertEqual(sm.snapshot, .disconnected, "starts disconnected")
    sm.setConnected(true)
    assertEqual(sm.snapshot.left, .unknown, "connected starts unknown")
    assertEqual(sm.snapshot.right, .unknown, "connected starts unknown")
    assertEqual(sm.snapshot.overall, .unknown, "overall starts unknown")
    assertTrue(sm.snapshot.hasActiveBud, "unknown connected state preserves controls")

    // Scenario A: Both out of case
    sm.process(reading: HeyMelodyPresenceDecoder.decodeWearPayload([0x00, 0x03, 0x01, 0x07, 0x02, 0x05, 0x03, 0x04])!)
    assertEqual(sm.snapshot.overall, .bothAvailable, "Scenario A")

    // Duplicate reading should not emit extra transitions
    let countBeforeDup = transitions.count
    sm.process(reading: HeyMelodyPresenceDecoder.decodeWearPayload([0x00, 0x03, 0x01, 0x07, 0x02, 0x05, 0x03, 0x04])!)
    assertEqual(transitions.count, countBeforeDup, "duplicate reading deduplicated")

    // Scenario B: Left in case, right outside
    sm.process(reading: HeyMelodyPresenceDecoder.decodeWearPayload([0x02, 0x03, 0x01, 0x04, 0x02, 0x07, 0x03, 0x04])!)
    assertEqual(sm.snapshot.overall, .rightOnly, "Left in case -> rightOnly")

    // Scenario C: Right in case, left outside
    sm.process(reading: HeyMelodyPresenceDecoder.decodeWearPayload([0x02, 0x03, 0x01, 0x05, 0x02, 0x00, 0x03, 0x04])!)
    assertEqual(sm.snapshot.overall, .leftOnly, "Right in case -> leftOnly")

    // Scenario D: Both in case
    sm.process(reading: HeyMelodyPresenceDecoder.decodeWearPayload([0x02, 0x03, 0x01, 0x00, 0x02, 0x04, 0x03, 0x04])!)
    assertEqual(sm.snapshot.overall, .bothInCase, "Scenario D")
    assertTrue(!sm.snapshot.hasActiveBud, "bothInCase has no active bud")

    // Scenario 8: Case opened and closed without removing an earbud
    sm.process(reading: HeyMelodyPresenceDecoder.decodeWearPayload([0x02, 0x03, 0x01, 0x00, 0x02, 0x00, 0x03, 0x00])!)
    assertEqual(sm.snapshot.overall, .bothInCase, "lid closed stays bothInCase")
    sm.process(reading: HeyMelodyPresenceDecoder.decodeWearPayload([0x02, 0x03, 0x01, 0x04, 0x02, 0x04, 0x03, 0x04])!)
    assertEqual(sm.snapshot.overall, .bothInCase, "lid opened without removing buds stays bothInCase")

    // Scenario E: Left removed, then right removed
    sm.process(reading: HeyMelodyPresenceDecoder.decodeWearPayload([0x02, 0x03, 0x01, 0x05, 0x02, 0x04, 0x03, 0x04])!)
    assertEqual(sm.snapshot.overall, .leftOnly, "left removed -> leftOnly")
    sm.process(reading: HeyMelodyPresenceDecoder.decodeWearPayload([0x02, 0x03, 0x01, 0x07, 0x02, 0x05, 0x03, 0x04])!)
    assertEqual(sm.snapshot.overall, .bothAvailable, "both removed -> bothAvailable")

    // Scenario 9: Disconnect and reconnect
    sm.setConnected(false)
    assertEqual(sm.snapshot, .disconnected, "disconnected resets snapshot")
    sm.setConnected(true)
    assertEqual(sm.snapshot.overall, .unknown, "reconnect starts unknown")

    // Missing data never implies inCase
    sm.process(reading: EarbudPresenceReading(left: (.outOfCase, .outOfEar), right: nil, chargingCase: nil))
    assertEqual(sm.snapshot.left, .outOfCase, "partial reading updates left")
    assertEqual(sm.snapshot.right, .unknown, "missing right stays unknown, never inCase")
    assertEqual(sm.snapshot.overall, .unknown, "overall stays unknown when right is unknown")
}

func testInCaseDebounceAbsorbsNoise() {
    let sm = EarbudPresenceStateMachine(inCaseDebounce: 0.2) { _ in }
    sm.setConnected(true)
    sm.process(reading: HeyMelodyPresenceDecoder.decodeWearPayload([0x00, 0x03, 0x01, 0x07, 0x02, 0x07, 0x03, 0x04])!)
    assertEqual(sm.snapshot.overall, .bothAvailable, "initial bothAvailable")

    // Brief noisy bounce to inCase then back to outOfCase within 50ms
    sm.process(reading: HeyMelodyPresenceDecoder.decodeWearPayload([0x02, 0x03, 0x01, 0x04, 0x02, 0x07, 0x03, 0x04])!)
    assertEqual(sm.snapshot.left, .outOfCase, "inCase is debounced")
    sm.process(reading: HeyMelodyPresenceDecoder.decodeWearPayload([0x02, 0x03, 0x01, 0x07, 0x02, 0x07, 0x03, 0x04])!)
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    assertEqual(sm.snapshot.left, .outOfCase, "cancelled debounce keeps left outOfCase")

    // Sustained inCase transition completes after debounce window
    sm.process(reading: HeyMelodyPresenceDecoder.decodeWearPayload([0x02, 0x03, 0x01, 0x04, 0x02, 0x07, 0x03, 0x04])!)
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    assertEqual(sm.snapshot.left, .inCase, "sustained inCase commits after debounce")
    assertEqual(sm.snapshot.overall, .rightOnly, "overall becomes rightOnly after debounce")
}

@main
struct TestRunner {
    static func main() {
        testDecoderWithRealOnePlusBuds4Payloads()
        testStateMachineTransitions()
        testInCaseDebounceAbsorbsNoise()
        print("All EarbudPresence tests passed.")
    }
}
