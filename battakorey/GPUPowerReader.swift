import Foundation
import IOKit

struct GPUPowerReading: Equatable {
    let filteredWatts: Double?
    let absoluteLimitWatts: Double?
    let maximumPowerWatts: Double?
    let sampledAt: Date

    init(
        filteredWatts: Double?,
        absoluteLimitWatts: Double? = nil,
        maximumPowerWatts: Double? = nil,
        sampledAt: Date = Date()
    ) {
        self.filteredWatts = filteredWatts
        self.absoluteLimitWatts = absoluteLimitWatts
        self.maximumPowerWatts = maximumPowerWatts
        self.sampledAt = sampledAt
    }

    var filteredPower: ElectricalObservation? {
        filteredWatts.map {
            ElectricalObservation(
                value: $0,
                unit: .watts,
                kind: .estimated,
                domain: .component,
                direction: nil,
                source: .gpuAccelerator,
                sampledAt: sampledAt,
                measurementWindow: nil,
                freshnessLimit: PowerObservationFreshness.live,
                stability: .undocumentedSchema,
                accessTier: .enhanced,
                confidence: .medium
            )
        }
    }

    var powerLimit: ElectricalObservation? {
        (absoluteLimitWatts ?? maximumPowerWatts).map {
            ElectricalObservation(
                value: $0,
                unit: .watts,
                kind: .rated,
                domain: .component,
                direction: nil,
                source: .gpuAccelerator,
                sampledAt: sampledAt,
                measurementWindow: nil,
                freshnessLimit: PowerObservationFreshness.capability,
                stability: .undocumentedSchema,
                accessTier: .enhanced,
                confidence: .medium
            )
        }
    }
}

enum GPUPowerDecoder {
    static func reading(
        from properties: [String: Any],
        sampledAt: Date = Date()
    ) -> GPUPowerReading? {
        let filteredWatts = watts(
            in: properties,
            key: GPUPowerRegistryKey.filteredPower,
            range: GPUPowerValueLimits.filteredPowerWatts
        )
        let absoluteLimitWatts = watts(
            in: properties,
            key: GPUPowerRegistryKey.absoluteLimit,
            range: GPUPowerValueLimits.powerLimitWatts
        )
        let maximumPowerWatts = watts(
            in: properties,
            key: GPUPowerRegistryKey.maximumPower,
            range: GPUPowerValueLimits.powerLimitWatts
        )

        guard filteredWatts != nil
            || absoluteLimitWatts != nil
            || maximumPowerWatts != nil else {
            return nil
        }

        return GPUPowerReading(
            filteredWatts: filteredWatts,
            absoluteLimitWatts: absoluteLimitWatts,
            maximumPowerWatts: maximumPowerWatts,
            sampledAt: sampledAt
        )
    }

    private static func watts(
        in properties: [String: Any],
        key: String,
        range: ClosedRange<Double>
    ) -> Double? {
        guard let number = properties[key] as? NSNumber else { return nil }
        let milliwatts = number.doubleValue
        guard milliwatts.isFinite else { return nil }
        let watts = milliwatts / PowerUnitConversion.milliUnitsPerUnit
        return range.contains(watts) ? watts : nil
    }
}

final class GPUPowerReader {
    private let keys = [
        GPUPowerRegistryKey.filteredPower,
        GPUPowerRegistryKey.absoluteLimit,
        GPUPowerRegistryKey.maximumPower
    ]

    func read(at date: Date = Date()) -> GPUPowerReading? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(
            kIOMainPortDefault,
            IOServiceMatching("IOAccelerator"),
            &iterator
        ) == kIOReturnSuccess else {
            return nil
        }
        defer { IOObjectRelease(iterator) }

        while true {
            let service = IOIteratorNext(iterator)
            guard service != IO_OBJECT_NULL else { break }
            defer { IOObjectRelease(service) }

            var properties: [String: Any] = [:]
            for key in keys {
                if let value = IORegistryEntryCreateCFProperty(
                    service,
                    key as CFString,
                    kCFAllocatorDefault,
                    GPUPowerRegistryOption.none
                )?.takeRetainedValue() {
                    properties[key] = value
                }
            }
            if let reading = GPUPowerDecoder.reading(from: properties, sampledAt: date) {
                return reading
            }
        }
        return nil
    }
}

private enum GPUPowerRegistryKey {
    static let filteredPower = "GetFilteredGPUPower"
    static let absoluteLimit = "GetMaxGPUAbsolutePower"
    static let maximumPower = "GetGPUMaxPower"
}

private enum GPUPowerValueLimits {
    static let filteredPowerWatts = 0.0...500.0
    static let powerLimitWatts = 1.0...500.0
}

private enum GPUPowerRegistryOption {
    static let none: IOOptionBits = 0
}
