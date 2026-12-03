import Foundation
import IOKit

struct PortPowerOption: Equatable {
    let voltageVolts: Double
    let maximumCurrentAmps: Double?
    let maximumPowerWatts: Double?
}

enum PortPowerSourceKind: Equatable {
    case usbPD
    case usbTypeC
    case brickIdentity
    case unknown(String)
}

enum PortPowerConnectorKind: Equatable, Hashable {
    case usbTypeC
    case magSafe
    case unknown(String)
}

struct PortPowerSourceReading: Equatable {
    let portNumber: Int
    let connectorKind: PortPowerConnectorKind
    let kind: PortPowerSourceKind
    let advertisedOptions: [PortPowerOption]
    let selectedOption: PortPowerOption?
    let connectionActive: Bool?

    init(
        portNumber: Int,
        connectorKind: PortPowerConnectorKind = .usbTypeC,
        kind: PortPowerSourceKind,
        advertisedOptions: [PortPowerOption],
        selectedOption: PortPowerOption?,
        connectionActive: Bool?
    ) {
        self.portNumber = portNumber
        self.connectorKind = connectorKind
        self.kind = kind
        self.advertisedOptions = advertisedOptions
        self.selectedOption = selectedOption
        self.connectionActive = connectionActive
    }
}

struct PortPowerReading: Equatable {
    let sources: [PortPowerSourceReading]
    let sampledAt: Date
}

enum PortPowerDecoder {
    static func option(from value: Any?) -> PortPowerOption? {
        guard let values = value as? [String: Any],
              let voltage = positiveInteger(values["Voltage (mV)"]) else {
            return nil
        }
        let current = positiveInteger(values["Max Current (mA)"])
        let reportedPower = positiveInteger(values["Max Power (mW)"])
        let power = reportedPower ?? current.map {
            voltage * $0 / PortPowerUnit.milliVoltMilliAmpPerMilliwatt
        }
        return PortPowerOption(
            voltageVolts: Double(voltage) / PowerUnitConversion.milliUnitsPerUnit,
            maximumCurrentAmps: current.map {
                Double($0) / PowerUnitConversion.milliUnitsPerUnit
            },
            maximumPowerWatts: power.map {
                Double($0) / PowerUnitConversion.milliUnitsPerUnit
            }
        )
    }

    static func options(from value: Any?) -> [PortPowerOption] {
        let values: [Any]
        if let array = value as? [Any] {
            values = array
        } else if let set = value as? NSSet {
            values = set.allObjects
        } else {
            values = []
        }
        return values.compactMap(option).sorted {
            ($0.maximumPowerWatts ?? 0, $0.voltageVolts)
                > ($1.maximumPowerWatts ?? 0, $1.voltageVolts)
        }
    }

    static func kind(from name: String?) -> PortPowerSourceKind {
        switch name {
        case "USB-PD": return .usbPD
        case "TypeC": return .usbTypeC
        case "Brick ID": return .brickIdentity
        case let name?: return .unknown(name)
        case nil: return .unknown("")
        }
    }

    static func connectorKind(type: Int?, description: String?) -> PortPowerConnectorKind? {
        if let description {
            if description == "USB-C" {
                return .usbTypeC
            }
            if description.hasPrefix("MagSafe") {
                return .magSafe
            }
        }
        if type == PortRegistryValue.usbTypeC {
            return .usbTypeC
        }
        return nil
    }

    private static func positiveInteger(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, number.intValue > 0 else { return nil }
        return number.intValue
    }
}

final class PortPowerReader {
    private struct PortConnectionKey: Hashable {
        let connectorKind: PortPowerConnectorKind
        let portNumber: Int
    }

    private let portClasses = [
        "IOPort",
        "AppleHPMInterfaceType10",
        "AppleHPMInterfaceType11",
        "AppleHPMInterfaceType12",
        "AppleHPMInterfaceType18",
        "AppleTCControllerType10",
        "AppleTCControllerType11"
    ]

    func read(at date: Date = Date()) -> PortPowerReading? {
        let connections = portConnections()
        var sources: [PortPowerSourceReading] = []
        enumerate("IOPortFeaturePowerSource") { service in
            let parentContext = parentPortContext(of: service)
            guard let connectorKind = connectorKind(of: service) ?? parentContext.connectorKind,
                  let portNumber = portNumber(of: service) ?? parentContext.portNumber else {
                return
            }
            let key = PortConnectionKey(connectorKind: connectorKind, portNumber: portNumber)
            let connectionActive = parentContext.connectionActive ?? connections[key]
            let source = PortPowerSourceReading(
                portNumber: portNumber,
                connectorKind: connectorKind,
                kind: PortPowerDecoder.kind(from: property("PowerSourceName", of: service) as? String),
                advertisedOptions: PortPowerDecoder.options(
                    from: property("PowerSourceOptions", of: service)
                ),
                selectedOption: PortPowerDecoder.option(
                    from: property("WinningPowerSourceOption", of: service)
                ),
                connectionActive: connectionActive
            )
            if !source.advertisedOptions.isEmpty || source.selectedOption != nil {
                sources.append(source)
            }
        }
        guard !sources.isEmpty else { return nil }
        sources.sort {
            (connectorSortOrder($0.connectorKind), $0.portNumber, sortOrder($0.kind))
                < (connectorSortOrder($1.connectorKind), $1.portNumber, sortOrder($1.kind))
        }
        return PortPowerReading(sources: sources, sampledAt: date)
    }

    private func portConnections() -> [PortConnectionKey: Bool] {
        var connections: [PortConnectionKey: Bool] = [:]
        for className in portClasses {
            enumerate(className) { service in
                guard let connectorKind = connectorKind(of: service),
                      let number = portNumber(of: service),
                      let active = boolean("ConnectionActive", of: service) else {
                    return
                }
                let key = PortConnectionKey(connectorKind: connectorKind, portNumber: number)
                connections[key] = (connections[key] ?? false) || active
            }
        }
        return connections
    }

    private func parentPortContext(of service: io_service_t) -> (
        connectorKind: PortPowerConnectorKind?,
        portNumber: Int?,
        connectionActive: Bool?
    ) {
        var current = service
        var ownsCurrent = false
        var resolvedKind: PortPowerConnectorKind?
        var resolvedNumber: Int?
        var resolvedActive: Bool?

        for _ in 0..<PortRegistryLookup.maxParentHops {
            var parent: io_registry_entry_t = 0
            let status = IORegistryEntryGetParentEntry(current, kIOServicePlane, &parent)
            if ownsCurrent {
                IOObjectRelease(current)
                ownsCurrent = false
            }
            guard status == KERN_SUCCESS, parent != IO_OBJECT_NULL else { break }
            current = parent
            ownsCurrent = true

            if resolvedKind == nil {
                resolvedKind = connectorKind(of: current)
            }
            if resolvedNumber == nil {
                resolvedNumber = portNumber(of: current)
            }
            if resolvedActive == nil {
                resolvedActive = boolean("ConnectionActive", of: current)
            }
            if resolvedKind != nil, resolvedNumber != nil, resolvedActive != nil {
                break
            }
        }
        if ownsCurrent {
            IOObjectRelease(current)
        }
        return (resolvedKind, resolvedNumber, resolvedActive)
    }

    private func connectorKind(of service: io_registry_entry_t) -> PortPowerConnectorKind? {
        let type = integer("ParentBuiltInPortType", of: service)
            ?? integer("ParentPortType", of: service)
            ?? integer("PortType", of: service)
        let description = property("ParentBuiltInPortTypeDescription", of: service) as? String
            ?? property("ParentPortTypeDescription", of: service) as? String
            ?? property("PortTypeDescription", of: service) as? String
        return PortPowerDecoder.connectorKind(type: type, description: description)
    }

    private func portNumber(of service: io_registry_entry_t) -> Int? {
        let value = integer("ParentBuiltInPortNumber", of: service)
            ?? integer("ParentPortNumber", of: service)
            ?? integer("PortNumber", of: service)
        guard let value, value > 0 else { return nil }
        return value
    }

    private func boolean(_ key: String, of service: io_registry_entry_t) -> Bool? {
        (property(key, of: service) as? NSNumber)?.boolValue
    }

    private func integer(_ key: String, of service: io_registry_entry_t) -> Int? {
        (property(key, of: service) as? NSNumber)?.intValue
    }

    private func property(_ key: String, of service: io_registry_entry_t) -> Any? {
        IORegistryEntryCreateCFProperty(
            service,
            key as CFString,
            kCFAllocatorDefault,
            IORegistryReadOption.none
        )?.takeRetainedValue()
    }

    private func enumerate(_ className: String, body: (io_service_t) -> Void) {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(
            kIOMainPortDefault,
            IOServiceMatching(className),
            &iterator
        ) == kIOReturnSuccess else {
            return
        }
        defer { IOObjectRelease(iterator) }

        while true {
            let service = IOIteratorNext(iterator)
            guard service != IO_OBJECT_NULL else { break }
            body(service)
            IOObjectRelease(service)
        }
    }

    private func connectorSortOrder(_ kind: PortPowerConnectorKind) -> Int {
        switch kind {
        case .magSafe: return 0
        case .usbTypeC: return 1
        case .unknown: return 2
        }
    }

    private func sortOrder(_ kind: PortPowerSourceKind) -> Int {
        switch kind {
        case .usbPD: return 0
        case .usbTypeC: return 1
        case .brickIdentity: return 2
        case .unknown: return 3
        }
    }
}

private enum PortPowerUnit {
    static let milliVoltMilliAmpPerMilliwatt = 1_000
}

private enum PortRegistryValue {
    static let usbTypeC = 2
}

private enum PortRegistryLookup {
    static let maxParentHops = 3
}

private enum IORegistryReadOption {
    static let none: IOOptionBits = 0
}
