import IOKit.pwr_mgt
import XCTest
@testable import battakorey

final class PowerConditionReaderTests: XCTestCase {
    func testDecodesDetailedSystemLoadAdvisory() throws {
        let advisory = try XCTUnwrap(PowerConditionDecoder.systemLoadAdvisory(from: [
            kIOSystemLoadAdvisoryCombinedLevelKey: Int(kIOSystemLoadAdvisoryLevelOK),
            kIOSystemLoadAdvisoryThermalLevelKey: Int(kIOSystemLoadAdvisoryLevelGreat),
            kIOSystemLoadAdvisoryBatteryLevelKey: Int(kIOSystemLoadAdvisoryLevelBad),
            kIOSystemLoadAdvisoryUserLevelKey: Int(kIOSystemLoadAdvisoryLevelOK)
        ]))

        XCTAssertEqual(advisory.combined, .ok)
        XCTAssertEqual(advisory.thermal, .great)
        XCTAssertEqual(advisory.battery, .bad)
        XCTAssertEqual(advisory.user, .ok)
    }

    func testRejectsMissingOrUnknownCombinedSystemLoadAdvisory() {
        XCTAssertNil(PowerConditionDecoder.systemLoadAdvisory(from: [:]))
        XCTAssertNil(PowerConditionDecoder.systemLoadAdvisory(from: [
            kIOSystemLoadAdvisoryCombinedLevelKey: 99
        ]))
    }

    func testDecodesThermalWarningAndCPUPowerLimits() throws {
        XCTAssertEqual(PowerConditionDecoder.thermalWarning(from: UInt32(kIOPMThermalLevelNormal)), .normal)
        XCTAssertEqual(PowerConditionDecoder.thermalWarning(from: UInt32(kIOPMThermalLevelWarning)), .warning)
        XCTAssertEqual(PowerConditionDecoder.thermalWarning(from: UInt32(kIOPMThermalLevelCritical)), .critical)
        XCTAssertNil(PowerConditionDecoder.thermalWarning(from: 999))

        let limits = try XCTUnwrap(PowerConditionDecoder.cpuPowerLimits(from: [
            kIOPMCPUPowerLimitProcessorSpeedKey: 80,
            kIOPMCPUPowerLimitSchedulerTimeKey: 95,
            kIOPMCPUPowerLimitProcessorCountKey: 8
        ]))
        XCTAssertEqual(limits.processorSpeedPercentage, 80)
        XCTAssertEqual(limits.schedulerTimePercentage, 95)
        XCTAssertEqual(limits.availableCPUCount, 8)
        XCTAssertNil(PowerConditionDecoder.cpuPowerLimits(from: [:]))
    }
}
