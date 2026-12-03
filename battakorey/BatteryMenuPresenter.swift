import Foundation

struct BatteryMenuRow: Equatable {
    let id: BatteryMenuItemID
    let title: String
    let value: String
}

struct BatteryMenuSection: Equatable {
    let title: String?
    let rows: [BatteryMenuRow]
}

struct BatteryMenuPresenter {
    func sections(
        for battery: BatterySnapshot,
        visibility: BatteryMenuVisibility = .all
    ) -> [BatteryMenuSection] {
        var sections = [
            BatteryMenuSection(title: nil, rows: statusRows(for: battery)),
            BatteryMenuSection(title: "Capacity", rows: capacityRows(for: battery)),
            BatteryMenuSection(title: "Electrical", rows: electricalRows(for: battery))
        ]

        let componentPowerRows = componentPowerRows(for: battery)
        if !componentPowerRows.isEmpty {
            sections.append(BatteryMenuSection(title: "Component Estimates", rows: componentPowerRows))
        }

        let adapterRows = adapterRows(for: battery)
        if !adapterRows.isEmpty {
            sections.append(BatteryMenuSection(title: "Power Adapter", rows: adapterRows))
        }

        let diagnosticRows = diagnosticRows(for: battery)
        if !diagnosticRows.isEmpty {
            sections.append(BatteryMenuSection(title: "Diagnostics", rows: diagnosticRows))
        }
        return filtered(sections, visibility: visibility, hasBattery: battery.hasBattery)
    }

    func detailSections(
        for battery: BatterySnapshot,
        visibility: BatteryMenuVisibility = .all
    ) -> [BatteryMenuSection] {
        filtered([
            BatteryMenuSection(title: "Cells", rows: cellRows(for: battery)),
            BatteryMenuSection(title: "Lifetime", rows: lifetimeRows(for: battery))
        ], visibility: visibility, hasBattery: battery.hasBattery)
    }

    private func statusRows(for battery: BatterySnapshot) -> [BatteryMenuRow] {
        var rows: [BatteryMenuRow] = []
        if battery.shouldWarnAboutMissingBattery {
            rows.append(BatteryMenuRow(
                id: .missingBatteryWarning,
                title: "Battery Warning",
                value: "No Battery Detected"
            ))
        }
        rows.append(contentsOf: [
            BatteryMenuRow(
                id: .batteryLevel,
                title: "Battery",
                value: "\(battery.chargePercentage)%"
            ),
            BatteryMenuRow(id: .status, title: "Status", value: status(for: battery)),
            BatteryMenuRow(
                id: .powerSource,
                title: "Power Source",
                value: powerSource(for: battery.powerSource)
            )
        ])

        if battery.isCharging {
            rows.append(BatteryMenuRow(
                id: .timeRemaining,
                title: "Time to Full",
                value: formattedTime(battery.timeRemainingMinutes)
            ))
        } else if battery.powerSource == .battery {
            rows.append(BatteryMenuRow(
                id: .timeRemaining,
                title: "Time to Empty",
                value: formattedTime(battery.timeRemainingMinutes)
            ))
        }
        return rows
    }

    private func capacityRows(for battery: BatterySnapshot) -> [BatteryMenuRow] {
        var rows: [BatteryMenuRow] = []
        appendCapacity(
            battery.currentCapacityMAh,
            id: .currentCharge,
            title: "Current Charge",
            to: &rows
        )
        appendCapacity(
            battery.fullChargeCapacityMAh,
            id: .fullCharge,
            title: "Full Charge",
            to: &rows
        )
        if battery.rawMaximumCapacityMAh != battery.fullChargeCapacityMAh {
            appendCapacity(
                battery.rawMaximumCapacityMAh,
                id: .rawMaximum,
                title: "Raw Maximum",
                to: &rows
            )
        }
        appendCapacity(
            battery.designCapacityMAh,
            id: .designCapacity,
            title: "Design Capacity",
            to: &rows
        )

        if let maximumCapacity = battery.officialMaximumCapacityPercentage {
            rows.append(BatteryMenuRow(
                id: .maximumCapacity,
                title: "Maximum Capacity",
                value: "\(maximumCapacity)%"
            ))
        }
        if let condition = battery.officialCondition {
            rows.append(BatteryMenuRow(
                id: .batteryCondition,
                title: "Condition",
                value: condition
            ))
        }
        if let retention = battery.rawCapacityRatioPercentage {
            rows.append(BatteryMenuRow(
                id: .capacityRetention,
                title: "Raw Capacity Ratio",
                value: String(format: "%.1f%%", retention)
            ))
        }

        if let cycles = battery.cycleCount {
            let value: String
            if let designCycles = battery.designCycleCount, designCycles > 0 {
                value = String(
                    format: "%d / %d (%.1f%%)",
                    cycles,
                    designCycles,
                    Double(cycles) / Double(designCycles) * PowerPercentage.fullScale
                )
            } else {
                value = "\(cycles)"
            }
            rows.append(BatteryMenuRow(id: .cycles, title: "Cycles", value: value))
        }
        return rows
    }

    private func electricalRows(for battery: BatterySnapshot) -> [BatteryMenuRow] {
        var rows: [BatteryMenuRow] = []
        if let temperature = battery.temperatureCelsius {
            rows.append(BatteryMenuRow(
                id: .temperature,
                title: "Temperature",
                value: String(format: "%.1f °C", temperature)
            ))
        }
        if let voltage = battery.voltageVolts {
            rows.append(BatteryMenuRow(
                id: .voltage,
                title: "Voltage",
                value: String(format: "%.3f V", voltage)
            ))
        }
        if let current = battery.currentAmps {
            rows.append(BatteryMenuRow(
                id: .current,
                title: "Current",
                value: String(format: "%+.3f A", current)
            ))
        }
        if let power = battery.batteryFlow?.value {
            rows.append(BatteryMenuRow(
                id: .batteryPower,
                title: "Battery Flow",
                value: String(format: "%+.1f W", power)
            ))
        }
        if let target = battery.chargingTargetPower?.value {
            rows.append(BatteryMenuRow(
                id: .chargeTarget,
                title: "Controller Charge Target",
                value: String(format: "%.1f W", target)
            ))
        }
        if let systemPower = battery.liveSystemPower?.value {
            rows.append(BatteryMenuRow(
                id: .systemPower,
                title: "System Power",
                value: String(format: "%.1f W", systemPower)
            ))
        }
        if let systemPower = battery.controllerSystemLoad?.value {
            rows.append(BatteryMenuRow(
                id: .systemDraw,
                title: "Controller System Load",
                value: String(format: "%.1f W", systemPower)
            ))
        }
        return rows
    }

    private func adapterRows(for battery: BatterySnapshot) -> [BatteryMenuRow] {
        var rows: [BatteryMenuRow] = []
        if let watts = battery.adapterRating?.value {
            rows.append(BatteryMenuRow(
                id: .adapterRating,
                title: "Adapter Rating",
                value: String(format: "%.0f W", watts)
            ))
        }
        if let capability = battery.adapterCapability {
            rows.append(BatteryMenuRow(
                id: .powerContract,
                title: "Adapter Electrical Capability",
                value: formattedContract(capability)
            ))
        }
        for contract in battery.negotiatedPowerContracts {
            rows.append(BatteryMenuRow(
                id: .pdContract,
                title: pdContractTitle(for: contract.connectorKind),
                value: formattedContract(contract)
            ))
        }
        if let inputPower = battery.liveInputPower?.value {
            rows.append(BatteryMenuRow(
                id: .liveInput,
                title: "Live Input",
                value: String(format: "%.1f W", inputPower)
            ))
        }
        if let voltage = battery.inputVoltage?.value, let current = battery.inputCurrent?.value {
            rows.append(BatteryMenuRow(
                id: .dcInputRail,
                title: "DC Input Rail",
                value: String(format: "%.2fV @ %.2fA", voltage, current)
            ))
        }
        if let wallPower = battery.estimatedWallPower?.value {
            rows.append(BatteryMenuRow(
                id: .wallPower,
                title: "Estimated Wall Power",
                value: String(format: "%.1f W", wallPower)
            ))
        }
        if let adapterLoss = battery.adapterEfficiencyLoss?.value {
            rows.append(BatteryMenuRow(
                id: .adapterLoss,
                title: "Adapter Conversion Loss",
                value: String(format: "%.1f W", adapterLoss)
            ))
        }
        return rows
    }

    private func componentPowerRows(for battery: BatterySnapshot) -> [BatteryMenuRow] {
        var rows: [BatteryMenuRow] = []
        appendPower(battery.ioReportPower?.cpuPower, id: .cpuPower, title: "CPU", to: &rows)
        appendPower(battery.effectiveGPUPower, id: .gpuPower, title: "GPU", to: &rows)
        if let gpuLimit = battery.gpuPowerLimit,
           gpuLimit.unit == .watts,
           gpuLimit.value.isFinite,
           gpuLimit.value > 0 {
            rows.append(BatteryMenuRow(
                id: .gpuPowerLimit,
                title: "GPU Power Limit",
                value: String(format: "%.1f W", gpuLimit.value)
            ))
        }
        appendPower(battery.ioReportPower?.anePower, id: .anePower, title: "Neural Engine", to: &rows)
        appendPower(battery.ioReportPower?.memoryPower, id: .memoryPower, title: "Memory", to: &rows)
        appendPower(
            battery.ioReportPower?.gpuMemoryPower,
            id: .gpuMemoryPower,
            title: "GPU SRAM",
            to: &rows
        )
        appendPower(
            battery.ioReportPower?.displayPower,
            id: .displayPower,
            title: "Built-in Display",
            to: &rows
        )
        appendPower(
            battery.ioReportPower?.externalDisplayPower,
            id: .externalDisplayPower,
            title: "External Displays",
            to: &rows
        )
        return rows
    }

    private func cellRows(for battery: BatterySnapshot) -> [BatteryMenuRow] {
        guard let cells = battery.cellDetails else { return [] }
        var rows: [BatteryMenuRow] = []
        if !cells.voltages.isEmpty {
            let values = cells.voltages.map { String(format: "%.3f", $0) }.joined(separator: " · ")
            rows.append(BatteryMenuRow(id: .cellVoltages, title: "Voltages", value: "\(values) V"))
        }
        if let delta = cells.voltageDeltaMillivolts {
            rows.append(BatteryMenuRow(
                id: .cellVoltageDelta,
                title: "Voltage Delta",
                value: "\(delta) mV"
            ))
        }
        if !cells.learnedCapacitiesMAh.isEmpty {
            let values = cells.learnedCapacitiesMAh.map(String.init).joined(separator: " · ")
            rows.append(BatteryMenuRow(
                id: .learnedQmax,
                title: "Learned Qmax",
                value: "\(values) mAh"
            ))
        }
        if let delta = cells.learnedCapacityDeltaMAh {
            rows.append(BatteryMenuRow(id: .qmaxDelta, title: "Qmax Delta", value: "\(delta) mAh"))
        }
        if !cells.resistances.isEmpty {
            rows.append(BatteryMenuRow(
                id: .resistance,
                title: "Resistance",
                value: cells.resistances.map(String.init).joined(separator: " · ")
            ))
        }
        if let delta = cells.resistanceDelta {
            rows.append(BatteryMenuRow(
                id: .resistanceDelta,
                title: "Resistance Delta",
                value: "\(delta)"
            ))
        }
        if let minimum = cells.dailyMinimumCharge, let maximum = cells.dailyMaximumCharge {
            rows.append(BatteryMenuRow(
                id: .dailyChargeRange,
                title: "Daily Charge Range",
                value: "\(minimum)% – \(maximum)%"
            ))
        }
        if let cycle = cells.cycleCountAtLastRelearn {
            rows.append(BatteryMenuRow(
                id: .lastGaugeRelearn,
                title: "Last Gauge Relearn",
                value: "Cycle \(cycle)"
            ))
        }
        if let writes = cells.dataFlashWriteCount {
            rows.append(BatteryMenuRow(
                id: .dataFlashWrites,
                title: "Data Flash Writes",
                value: "\(writes)"
            ))
        }
        if let events = cells.resistanceSenseOpenCount {
            rows.append(BatteryMenuRow(
                id: .rsenseOpenEvents,
                title: "Rsense Open Events",
                value: "\(events)"
            ))
        }
        if let reason = cells.qmaxDisqualificationReason {
            rows.append(BatteryMenuRow(
                id: .qmaxDisqualification,
                title: "Qmax Disqualification",
                value: formattedHex(reason)
            ))
        }
        return rows
    }

    private func lifetimeRows(for battery: BatterySnapshot) -> [BatteryMenuRow] {
        guard let lifetime = battery.lifetimeDetails else { return [] }
        var rows: [BatteryMenuRow] = []

        let temperatures = [
            lifetime.minimumTemperatureCelsius,
            lifetime.averageTemperatureCelsius,
            lifetime.maximumTemperatureCelsius
        ]
        if temperatures.contains(where: { $0 != nil }) {
            let value = temperatures
                .map { $0.map { String(format: "%.1f", $0) } ?? "—" }
                .joined(separator: " / ")
            rows.append(BatteryMenuRow(
                id: .lifetimeTemperatures,
                title: "Min / Avg / Max Temp",
                value: "\(value) °C"
            ))
        }
        if let minimum = lifetime.minimumPackVoltageVolts,
           let maximum = lifetime.maximumPackVoltageVolts {
            rows.append(BatteryMenuRow(
                id: .packVoltageRange,
                title: "Pack Voltage Range",
                value: String(format: "%.3f – %.3f V", minimum, maximum)
            ))
        }
        if lifetime.maximumChargeCurrentAmps != nil || lifetime.maximumDischargeCurrentAmps != nil {
            let charge = lifetime.maximumChargeCurrentAmps
                .map { String(format: "+%.3f", $0) } ?? "—"
            let discharge = lifetime.maximumDischargeCurrentAmps
                .map { String(format: "-%.3f", $0) } ?? "—"
            rows.append(BatteryMenuRow(
                id: .peakCurrent,
                title: "Peak Charge / Discharge",
                value: "\(charge) / \(discharge) A"
            ))
        }
        if let hours = lifetime.operatingTimeHours {
            rows.append(BatteryMenuRow(
                id: .operatingTime,
                title: "Operating Time",
                value: "\(hours) h"
            ))
        }
        return rows
    }

    private func diagnosticRows(for battery: BatterySnapshot) -> [BatteryMenuRow] {
        var rows: [BatteryMenuRow] = []
        if let interruption = battery.chargeInterruption {
            rows.append(BatteryMenuRow(
                id: .chargeInterruption,
                title: "Charging Hold",
                value: chargeInterruption(interruption)
            ))
        }
        if !battery.adapterErrors.isEmpty {
            rows.append(BatteryMenuRow(
                id: .adapterErrors,
                title: "Adapter Issue",
                value: battery.adapterErrors.map(adapterError).joined(separator: " · ")
            ))
        }
        if let condition = battery.publicHealthHint {
            rows.append(BatteryMenuRow(
                id: .publicHealthHint,
                title: "Public Health Hint",
                value: condition
            ))
        }
        if battery.capacityIsEstimated == true {
            rows.append(BatteryMenuRow(
                id: .capacityEstimated,
                title: "Capacity Reading",
                value: "Estimated"
            ))
        }
        if !battery.batteryFailureModes.isEmpty {
            rows.append(BatteryMenuRow(
                id: .batteryFailureModes,
                title: "Reported Battery Issues",
                value: battery.batteryFailureModes.joined(separator: " · ")
            ))
        }
        if let condition = battery.powerCondition {
            if let pressure = condition.thermalPressure {
                rows.append(BatteryMenuRow(
                    id: .thermalPressure,
                    title: "Thermal Pressure",
                    value: thermalPressure(pressure)
                ))
            }
            if let warning = condition.thermalWarning {
                rows.append(BatteryMenuRow(
                    id: .thermalWarning,
                    title: "Thermal Warning",
                    value: thermalWarning(warning)
                ))
            }
            if let advisory = condition.systemLoadAdvisory {
                rows.append(BatteryMenuRow(
                    id: .systemLoadAdvisory,
                    title: "System Load Advisory",
                    value: formattedSystemLoadAdvisory(advisory)
                ))
            }
            if let limits = condition.cpuPowerLimits {
                let values = [
                    limits.processorSpeedPercentage.map { "Speed \($0)%" },
                    limits.schedulerTimePercentage.map { "Scheduler \($0)%" },
                    limits.availableCPUCount.map { "\($0) CPUs" }
                ].compactMap { $0 }
                if !values.isEmpty {
                    rows.append(BatteryMenuRow(
                        id: .cpuPowerLimits,
                        title: "CPU Power Limits",
                        value: values.joined(separator: " · ")
                    ))
                }
            }
        }
        if let active = battery.optimizedChargingActive {
            rows.append(BatteryMenuRow(
                id: .optimizedCharging,
                title: "Optimized Charging",
                value: active ? "Active" : "Inactive"
            ))
        }
        if let active = battery.lowPowerModeActive {
            rows.append(BatteryMenuRow(
                id: .lowPowerMode,
                title: "Low Power Mode",
                value: active ? "On" : "Off"
            ))
        }
        if let status = battery.permanentFailureStatus {
            rows.append(BatteryMenuRow(
                id: .failureStatus,
                title: "Failure Status",
                value: formattedHex(status)
            ))
        }
        if let disconnects = battery.cellDisconnectCount {
            rows.append(BatteryMenuRow(
                id: .cellDisconnects,
                title: "Cell Disconnects",
                value: "\(disconnects)"
            ))
        }
        if let reason = battery.notChargingReason, reason != 0 {
            rows.append(BatteryMenuRow(
                id: .notChargingReason,
                title: "Not Charging Reason",
                value: formattedHex(reason)
            ))
        }
        if let reason = battery.slowChargingReason, reason != 0 {
            rows.append(BatteryMenuRow(
                id: .slowChargingReason,
                title: "Slow Charging Reason",
                value: formattedHex(reason)
            ))
        }
        return rows
    }

    private func appendCapacity(
        _ capacity: Int?,
        id: BatteryMenuItemID,
        title: String,
        to rows: inout [BatteryMenuRow]
    ) {
        guard let capacity else { return }
        rows.append(BatteryMenuRow(id: id, title: title, value: "\(capacity) mAh"))
    }

    private func appendPower(
        _ observation: ElectricalObservation?,
        id: BatteryMenuItemID,
        title: String,
        to rows: inout [BatteryMenuRow]
    ) {
        guard let observation,
              observation.unit == .watts,
              observation.value.isFinite,
              observation.value >= 0 else {
            return
        }
        rows.append(BatteryMenuRow(
            id: id,
            title: title,
            value: String(format: "%.2f W", observation.value)
        ))
    }

    private func filtered(
        _ sections: [BatteryMenuSection],
        visibility: BatteryMenuVisibility,
        hasBattery: Bool
    ) -> [BatteryMenuSection] {
        sections.compactMap { section in
            let rows = section.rows.filter {
                visibility.contains($0.id) && (hasBattery || !$0.id.requiresBattery)
            }
            let title = visibility.showsSectionTitles ? section.title : nil
            return rows.isEmpty ? nil : BatteryMenuSection(title: title, rows: rows)
        }
    }

    private func status(for battery: BatterySnapshot) -> String {
        if battery.isCharging {
            return "Charging"
        }
        if battery.isFullyCharged {
            return "Fully Charged"
        }
        if battery.powerSource == .ups && !battery.isExternallyPowered {
            return "On UPS Power"
        }
        if battery.isExternallyPowered {
            return "On AC Power"
        }
        return "Discharging"
    }

    private func powerSource(for source: BatterySnapshot.PowerSource) -> String {
        switch source {
        case .ac:
            return "AC Power"
        case .battery:
            return "Battery Power"
        case .ups:
            return "UPS Power"
        case let .unknown(name):
            return name
        }
    }

    private func formattedTime(_ minutes: Int?) -> String {
        guard let minutes else { return "Calculating…" }
        return "\(minutes / TimeUnit.minutesPerHour) h \(minutes % TimeUnit.minutesPerHour) m"
    }

    private func formattedContract(_ contract: PowerContract) -> String {
        var parts: [String] = []
        if let portNumber = contract.portNumber {
            parts.append("Port \(portNumber)")
        }
        if let current = contract.currentAmps {
            parts.append(String(format: "%.1fV @ %.1fA", contract.voltageVolts, current))
        } else {
            parts.append(String(format: "%.1f V", contract.voltageVolts))
        }
        if let power = contract.maximumPowerWatts {
            parts.append(String(format: "%.0f W", power))
        }
        return parts.joined(separator: " · ")
    }

    private func chargeInterruption(_ interruption: ChargeInterruption) -> String {
        switch interruption {
        case .highTemperature: return "Battery temperature is too high"
        case .lowTemperature: return "Battery temperature is too low"
        case .highOrLowTemperature: return "Battery temperature is outside the charging range"
        case .temperatureGradient: return "Battery temperature is uneven"
        case let .unknown(value): return value
        }
    }

    private func adapterError(_ error: AdapterError) -> String {
        switch error {
        case .insufficientAvailablePower: return "Insufficient available power"
        case .foreignObjectDetected: return "Foreign object detected"
        case .needsRepositioning: return "Reposition the device"
        case let .unknown(flags): return formattedHex(flags)
        }
    }

    private func thermalPressure(_ pressure: ThermalPressure) -> String {
        switch pressure {
        case .nominal: return "Nominal"
        case .fair: return "Fair"
        case .serious: return "Serious"
        case .critical: return "Critical"
        }
    }

    private func thermalWarning(_ warning: ThermalWarning) -> String {
        switch warning {
        case .normal: return "Normal"
        case .warning: return "Warning"
        case .critical: return "Critical"
        }
    }

    private func formattedSystemLoadAdvisory(_ advisory: SystemLoadAdvisory) -> String {
        let combined = systemLoadAdvisoryLevel(advisory.combined)
        if let thermal = advisory.thermal, thermal != advisory.combined {
            return "\(combined) · Thermal \(systemLoadAdvisoryLevel(thermal))"
        }
        return combined
    }

    private func systemLoadAdvisoryLevel(_ level: SystemLoadAdvisoryLevel) -> String {
        switch level {
        case .bad: return "Bad"
        case .ok: return "OK"
        case .great: return "Great"
        }
    }

    private func pdContractTitle(for connectorKind: PortPowerConnectorKind) -> String {
        switch connectorKind {
        case .magSafe:
            return "MagSafe PD Contract"
        case .usbTypeC, .unknown:
            return "USB-C PD Contract"
        }
    }

    private func formattedHex(_ value: Int) -> String {
        let digits = String(value, radix: 16, uppercase: true)
        let padding = max(0, DiagnosticFormat.hexadecimalWidth - digits.count)
        return "0x\(String(repeating: "0", count: padding))\(digits)"
    }
}

private enum TimeUnit {
    static let minutesPerHour = 60
}

private enum DiagnosticFormat {
    static let hexadecimalWidth = 8
}
