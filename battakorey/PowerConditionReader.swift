import Foundation
import IOKit.pwr_mgt

enum ThermalPressure: Equatable {
    case nominal
    case fair
    case serious
    case critical
}

enum ThermalWarning: Equatable {
    case normal
    case warning
    case critical
}

enum SystemLoadAdvisoryLevel: Equatable {
    case bad
    case ok
    case great
}

struct SystemLoadAdvisory: Equatable {
    let combined: SystemLoadAdvisoryLevel
    let thermal: SystemLoadAdvisoryLevel?
    let battery: SystemLoadAdvisoryLevel?
    let user: SystemLoadAdvisoryLevel?
}

struct CPUPowerLimits: Equatable {
    let processorSpeedPercentage: Int?
    let availableCPUCount: Int?
    let schedulerTimePercentage: Int?
}

struct PowerConditionReading: Equatable {
    let thermalPressure: ThermalPressure?
    let thermalWarning: ThermalWarning?
    let cpuPowerLimits: CPUPowerLimits?
    let systemLoadAdvisory: SystemLoadAdvisory?
    let isLowPowerModeEnabled: Bool?
    let sampledAt: Date

    init(
        thermalPressure: ThermalPressure?,
        thermalWarning: ThermalWarning?,
        cpuPowerLimits: CPUPowerLimits?,
        systemLoadAdvisory: SystemLoadAdvisory? = nil,
        isLowPowerModeEnabled: Bool? = nil,
        sampledAt: Date = Date()
    ) {
        self.thermalPressure = thermalPressure
        self.thermalWarning = thermalWarning
        self.cpuPowerLimits = cpuPowerLimits
        self.systemLoadAdvisory = systemLoadAdvisory
        self.isLowPowerModeEnabled = isLowPowerModeEnabled
        self.sampledAt = sampledAt
    }
}

enum PowerConditionDecoder {
    static func thermalWarning(from level: UInt32) -> ThermalWarning? {
        switch level {
        case UInt32(kIOPMThermalLevelNormal): return .normal
        case UInt32(kIOPMThermalLevelWarning): return .warning
        case UInt32(kIOPMThermalLevelCritical): return .critical
        default: return nil
        }
    }

    static func cpuPowerLimits(from values: [String: Any]) -> CPUPowerLimits? {
        let reading = CPUPowerLimits(
            processorSpeedPercentage: integer(kIOPMCPUPowerLimitProcessorSpeedKey, in: values),
            availableCPUCount: integer(kIOPMCPUPowerLimitProcessorCountKey, in: values),
            schedulerTimePercentage: integer(kIOPMCPUPowerLimitSchedulerTimeKey, in: values)
        )
        guard reading.processorSpeedPercentage != nil
            || reading.availableCPUCount != nil
            || reading.schedulerTimePercentage != nil else {
            return nil
        }
        return reading
    }

    static func systemLoadAdvisory(from values: [String: Any]) -> SystemLoadAdvisory? {
        guard let combinedRaw = integer(kIOSystemLoadAdvisoryCombinedLevelKey, in: values),
              let combined = systemLoadAdvisoryLevel(from: combinedRaw) else {
            return nil
        }
        return SystemLoadAdvisory(
            combined: combined,
            thermal: integer(kIOSystemLoadAdvisoryThermalLevelKey, in: values)
                .flatMap(systemLoadAdvisoryLevel),
            battery: integer(kIOSystemLoadAdvisoryBatteryLevelKey, in: values)
                .flatMap(systemLoadAdvisoryLevel),
            user: integer(kIOSystemLoadAdvisoryUserLevelKey, in: values)
                .flatMap(systemLoadAdvisoryLevel)
        )
    }

    static func systemLoadAdvisoryLevel(from value: Int) -> SystemLoadAdvisoryLevel? {
        switch value {
        case Int(kIOSystemLoadAdvisoryLevelBad): return .bad
        case Int(kIOSystemLoadAdvisoryLevelOK): return .ok
        case Int(kIOSystemLoadAdvisoryLevelGreat): return .great
        default: return nil
        }
    }

    private static func integer(_ key: String, in values: [String: Any]) -> Int? {
        (values[key] as? NSNumber)?.intValue
    }
}

struct PowerConditionReader {
    func read(at date: Date = Date()) -> PowerConditionReading {
        let processInfo = ProcessInfo.processInfo
        return PowerConditionReading(
            thermalPressure: thermalPressure(processInfo.thermalState),
            thermalWarning: thermalWarning(),
            cpuPowerLimits: cpuPowerLimits(),
            systemLoadAdvisory: systemLoadAdvisory(),
            isLowPowerModeEnabled: processInfo.isLowPowerModeEnabled,
            sampledAt: date
        )
    }

    private func thermalPressure(_ state: ProcessInfo.ThermalState) -> ThermalPressure? {
        switch state {
        case .nominal: return .nominal
        case .fair: return .fair
        case .serious: return .serious
        case .critical: return .critical
        @unknown default: return nil
        }
    }

    private func thermalWarning() -> ThermalWarning? {
        var level: UInt32 = 0
        guard IOPMGetThermalWarningLevel(&level) == kIOReturnSuccess else { return nil }
        return PowerConditionDecoder.thermalWarning(from: level)
    }

    private func cpuPowerLimits() -> CPUPowerLimits? {
        var unmanaged: Unmanaged<CFDictionary>?
        guard IOPMCopyCPUPowerStatus(&unmanaged) == kIOReturnSuccess,
              let values = unmanaged?.takeRetainedValue() as? [String: Any] else {
            return nil
        }
        return PowerConditionDecoder.cpuPowerLimits(from: values)
    }

    private func systemLoadAdvisory() -> SystemLoadAdvisory? {
        if let values = IOCopySystemLoadAdvisoryDetailed()?.takeRetainedValue() as? [String: Any],
           let detailed = PowerConditionDecoder.systemLoadAdvisory(from: values) {
            return detailed
        }
        let level = Int(IOGetSystemLoadAdvisory())
        guard let combined = PowerConditionDecoder.systemLoadAdvisoryLevel(from: level) else {
            return nil
        }
        return SystemLoadAdvisory(
            combined: combined,
            thermal: nil,
            battery: nil,
            user: nil
        )
    }
}
