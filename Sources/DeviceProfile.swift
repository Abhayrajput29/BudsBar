import Foundation

/// The transport that has positively identified a device. A Bluetooth name alone is never enough
/// to grant hardware controls: an adapter needs a service/protocol match before it can do so.
enum EarbudTransport: String, Equatable {
    case heyMelodyRFCOMM = "HeyMelody RFCOMM"
    case standardBluetooth = "Standard Bluetooth"
    case unknown = "Unknown"
}

enum EarbudAdapterID: String, Equatable {
    case heyMelody = "OnePlus / OPPO / realme"
    case genericBluetooth = "Generic Bluetooth"
}

enum CapabilityAvailability: String, Equatable {
    case available, unavailable, unknown
}

/// A read-only identity and capability snapshot consumed by presentation code. It deliberately
/// distinguishes unknown from unavailable so the UI never invents support for a generic device.
struct EarbudProfile: Equatable {
    let displayName: String
    let productID: String?
    let manufacturer: String?
    let adapter: EarbudAdapterID
    let transport: EarbudTransport
    let isVerifiedProtocol: Bool
    let capabilities: [DeviceFeature: CapabilityAvailability]

    static let unknown = EarbudProfile(displayName: "Earbuds", productID: nil, manufacturer: nil,
                                       adapter: .genericBluetooth, transport: .unknown,
                                       isVerifiedProtocol: false, capabilities: [:])

    func availability(of feature: DeviceFeature) -> CapabilityAvailability {
        capabilities[feature] ?? .unknown
    }
}

/// The adapter boundary is intentionally metadata-first. Commands remain in the verified
/// HeyMelody controller until another manufacturer protocol has been independently validated.
protocol EarbudProtocolAdapter {
    static var id: EarbudAdapterID { get }
    static func makeProfile(name: String, productID: String?, model: DeviceModel,
                            hasVerifiedService: Bool, capabilityBits: Set<Int>?) -> EarbudProfile
}

enum HeyMelodyAdapter: EarbudProtocolAdapter {
    static let id: EarbudAdapterID = .heyMelody

    static func makeProfile(name: String, productID: String?, model: DeviceModel,
                            hasVerifiedService: Bool, capabilityBits: Set<Int>?) -> EarbudProfile {
        let knownModel = !model.name.isEmpty
        var availability: [DeviceFeature: CapabilityAvailability] = [:]
        for feature in DeviceFeature.allCases {
            if let declared = model.features, !declared.contains(feature) {
                availability[feature] = .unavailable
            } else if let capabilityBits {
                availability[feature] = capabilityBits.contains(feature.capabilityBit) ? .available : .unavailable
            } else {
                // A catalog entry means the protocol is known, but feature discovery has not yet
                // completed. The existing controller still requires a successful read before UI.
                availability[feature] = knownModel ? .unknown : .unknown
            }
        }
        return EarbudProfile(displayName: knownModel ? model.name : name, productID: productID,
                             manufacturer: model.brand.rawValue.capitalized, adapter: id,
                             transport: .heyMelodyRFCOMM, isVerifiedProtocol: hasVerifiedService,
                             capabilities: availability)
    }
}

enum GenericBluetoothAdapter: EarbudProtocolAdapter {
    static let id: EarbudAdapterID = .genericBluetooth

    static func makeProfile(name: String, productID: String?, model: DeviceModel,
                            hasVerifiedService: Bool, capabilityBits: Set<Int>?) -> EarbudProfile {
        EarbudProfile(displayName: name, productID: productID, manufacturer: nil, adapter: id,
                      transport: .standardBluetooth, isVerifiedProtocol: false, capabilities: [:])
    }
}

enum EarbudAdapterRegistry {
    static func profile(name: String, productID: String?, model: DeviceModel,
                        hasHeyMelodyService: Bool, capabilityBits: Set<Int>?) -> EarbudProfile {
        if hasHeyMelodyService {
            return HeyMelodyAdapter.makeProfile(name: name, productID: productID, model: model,
                                                 hasVerifiedService: true, capabilityBits: capabilityBits)
        }
        return GenericBluetoothAdapter.makeProfile(name: name, productID: productID, model: model,
                                                   hasVerifiedService: false, capabilityBits: capabilityBits)
    }
}
