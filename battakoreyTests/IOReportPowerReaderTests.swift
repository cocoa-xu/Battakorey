import XCTest
@testable import battakorey

final class IOReportPowerReaderTests: XCTestCase {
    func testConvertsAndAggregatesEnergyChannels() throws {
        let reading = try XCTUnwrap(IOReportPowerDecoder.reading(
            from: [
                IOReportEnergySample(channel: "CPU Energy", unit: "mJ", energy: 2_250),
                IOReportEnergySample(channel: "DIE_1_CPU Energy", unit: "mJ", energy: 750),
                IOReportEnergySample(channel: "GPU Energy", unit: "nJ", energy: 750_000_000),
                IOReportEnergySample(channel: "ANE0", unit: "mJ", energy: 300),
                IOReportEnergySample(channel: "DRAM0", unit: "uJ", energy: 1_500_000),
                IOReportEnergySample(channel: "GPU SRAM", unit: "mJ", energy: 75),
                IOReportEnergySample(channel: "DISP", unit: "mJ", energy: 450),
                IOReportEnergySample(channel: "DISPEXT", unit: "mJ", energy: 150)
            ],
            duration: 1.5
        ))

        XCTAssertEqual(try XCTUnwrap(reading.cpuWatts), 2, accuracy: 0.000_001)
        XCTAssertEqual(try XCTUnwrap(reading.gpuWatts), 0.5, accuracy: 0.000_001)
        XCTAssertEqual(try XCTUnwrap(reading.aneWatts), 0.2, accuracy: 0.000_001)
        XCTAssertEqual(try XCTUnwrap(reading.memoryWatts), 1, accuracy: 0.000_001)
        XCTAssertEqual(try XCTUnwrap(reading.gpuMemoryWatts), 0.05, accuracy: 0.000_001)
        XCTAssertEqual(try XCTUnwrap(reading.displayWatts), 0.3, accuracy: 0.000_001)
        XCTAssertEqual(try XCTUnwrap(reading.externalDisplayWatts), 0.1, accuracy: 0.000_001)
        XCTAssertEqual(reading.cpuPower?.kind, .estimated)
        XCTAssertEqual(reading.cpuPower?.domain, .component)
        XCTAssertEqual(reading.cpuPower?.source, .ioReport)
        XCTAssertEqual(reading.cpuPower?.measurementWindow, 1.5)
        XCTAssertEqual(reading.cpuPower?.accessTier, .enhanced)
    }

    func testIgnoresInvalidSamplesWithoutRejectingZeroPower() throws {
        let reading = try XCTUnwrap(IOReportPowerDecoder.reading(
            from: [
                IOReportEnergySample(channel: "CPU Energy", unit: "mJ", energy: -1),
                IOReportEnergySample(channel: "GPU Energy", unit: "ticks", energy: 100),
                IOReportEnergySample(channel: "ANE", unit: "mJ", energy: 0)
            ],
            duration: 1
        ))

        XCTAssertNil(reading.cpuWatts)
        XCTAssertNil(reading.gpuWatts)
        XCTAssertEqual(reading.aneWatts, 0)
    }

    func testRejectsEmptyOrInvalidSamplingWindows() {
        let sample = IOReportEnergySample(channel: "CPU Energy", unit: "mJ", energy: 1_000)

        XCTAssertNil(IOReportPowerDecoder.reading(from: [], duration: 1))
        XCTAssertNil(IOReportPowerDecoder.reading(from: [sample], duration: 0))
        XCTAssertNil(IOReportPowerDecoder.reading(from: [sample], duration: .infinity))
        XCTAssertNil(IOReportPowerDecoder.reading(from: [sample], duration: 6))
    }

    func testPrefersExplicitDieAggregatesOverDuplicateGlobalCPUChannel() throws {
        let reading = try XCTUnwrap(IOReportPowerDecoder.reading(
            from: [
                IOReportEnergySample(channel: "CPU Energy", unit: "mJ", energy: 2_250),
                IOReportEnergySample(channel: "DIE_0_CPU Energy", unit: "mJ", energy: 2_250),
                IOReportEnergySample(channel: "DIE_1_CPU Energy", unit: "mJ", energy: 750)
            ],
            duration: 1.5
        ))

        XCTAssertEqual(try XCTUnwrap(reading.cpuWatts), 2, accuracy: 0.000_001)
        XCTAssertEqual(reading.measurementWindow, 1.5)
    }

    func testDecodesIndexedAndMultiDieDisplayChannelsWithoutOverlap() throws {
        let reading = try XCTUnwrap(IOReportPowerDecoder.reading(
            from: [
                IOReportEnergySample(channel: "CPU Energy", unit: "mJ", energy: 2_000),
                IOReportEnergySample(channel: "DISP0", unit: "mJ", energy: 400),
                IOReportEnergySample(channel: "DIE_1_DISP1", unit: "mJ", energy: 200),
                IOReportEnergySample(channel: "DISPEXT0", unit: "mJ", energy: 500),
                IOReportEnergySample(channel: "DIE_1_DISPEXT1", unit: "mJ", energy: 250)
            ],
            duration: 1
        ))

        XCTAssertEqual(try XCTUnwrap(reading.displayWatts), 0.6, accuracy: 0.000_001)
        XCTAssertEqual(try XCTUnwrap(reading.externalDisplayWatts), 0.75, accuracy: 0.000_001)
    }

    func testSuppressesGatedAllZeroPMGRChannelsWhilePreservingLiveGPUEnergy() throws {
        let reading = try XCTUnwrap(IOReportPowerDecoder.reading(
            from: [
                IOReportEnergySample(channel: "CPU Energy", unit: "mJ", energy: 0),
                IOReportEnergySample(channel: "ANE0", unit: "mJ", energy: 0),
                IOReportEnergySample(channel: "DRAM0", unit: "mJ", energy: 0),
                IOReportEnergySample(channel: "DISP0", unit: "mJ", energy: 0),
                IOReportEnergySample(channel: "DISPEXT0", unit: "mJ", energy: 0),
                IOReportEnergySample(channel: "GPU Energy", unit: "nJ", energy: 18_500_000_000)
            ],
            duration: 1
        ))

        XCTAssertNil(reading.cpuWatts)
        XCTAssertNil(reading.aneWatts)
        XCTAssertNil(reading.memoryWatts)
        XCTAssertNil(reading.displayWatts)
        XCTAssertNil(reading.externalDisplayWatts)
        XCTAssertEqual(try XCTUnwrap(reading.gpuWatts), 18.5, accuracy: 0.000_001)
    }

    func testReturnsNilWhenAllPMGRChannelsAreGatedZeroWithoutGPUChannel() {
        let reading = IOReportPowerDecoder.reading(
            from: [
                IOReportEnergySample(channel: "CPU Energy", unit: "mJ", energy: 0),
                IOReportEnergySample(channel: "ANE0", unit: "mJ", energy: 0),
                IOReportEnergySample(channel: "DRAM0", unit: "mJ", energy: 0)
            ],
            duration: 1
        )

        XCTAssertNil(reading)
    }

    func testTrackerReusesCachedReadingDuringRapidNotificationBursts() throws {
        var tracker = IOReportPowerTracker()
        let first = tracker.evaluate(
            samples: [
                IOReportEnergySample(channel: "CPU Energy", unit: "mJ", energy: 18_100),
                IOReportEnergySample(channel: "GPU Energy", unit: "nJ", energy: 260_000_000),
                IOReportEnergySample(channel: "DRAM0", unit: "mJ", energy: 3_650)
            ],
            duration: 1.0,
            at: 10.0,
            sampledAt: Date(timeIntervalSince1970: 1_000)
        )

        XCTAssertTrue(tracker.hasObservedLivePMGR)
        XCTAssertTrue(first.shouldAdvanceBaseline)
        XCTAssertEqual(try XCTUnwrap(first.reading?.cpuWatts), 18.1, accuracy: 0.001)
        XCTAssertFalse(tracker.shouldSample(lastAttemptTimestamp: 10.0, at: 10.02))
        XCTAssertFalse(tracker.shouldSample(lastAttemptTimestamp: 10.0, at: 10.50))
        XCTAssertTrue(tracker.shouldSample(lastAttemptTimestamp: 10.0, at: 10.75))

        let cached = try XCTUnwrap(tracker.cachedReading(at: 10.50))
        XCTAssertEqual(try XCTUnwrap(cached.cpuWatts), 18.1, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(cached.memoryWatts), 3.65, accuracy: 0.001)
    }

    func testTrackerDoesNotDropPMGRChannelsOnTransientZeroDeltaAfterLivePMGR() throws {
        var tracker = IOReportPowerTracker()
        let live = tracker.evaluate(
            samples: [
                IOReportEnergySample(channel: "CPU Energy", unit: "mJ", energy: 12_000),
                IOReportEnergySample(channel: "GPU Energy", unit: "nJ", energy: 500_000_000),
                IOReportEnergySample(channel: "DRAM0", unit: "mJ", energy: 2_500),
                IOReportEnergySample(channel: "DISP0", unit: "mJ", energy: 400)
            ],
            duration: 1.0,
            at: 10.0,
            sampledAt: Date(timeIntervalSince1970: 1_000)
        )
        XCTAssertTrue(tracker.hasObservedLivePMGR)
        XCTAssertEqual(try XCTUnwrap(live.reading?.cpuWatts), 12.0, accuracy: 0.001)

        // Simulate a tick where PMGR has not flushed its next epoch yet while GPU updated.
        let transientZero = tracker.evaluate(
            samples: [
                IOReportEnergySample(channel: "CPU Energy", unit: "mJ", energy: 0),
                IOReportEnergySample(channel: "GPU Energy", unit: "nJ", energy: 850_000_000),
                IOReportEnergySample(channel: "DRAM0", unit: "mJ", energy: 0),
                IOReportEnergySample(channel: "DISP0", unit: "mJ", energy: 0)
            ],
            duration: 1.0,
            at: 11.0,
            sampledAt: Date(timeIntervalSince1970: 1_001)
        )

        XCTAssertFalse(transientZero.shouldAdvanceBaseline)
        XCTAssertEqual(try XCTUnwrap(transientZero.reading?.cpuWatts), 12.0, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(transientZero.reading?.memoryWatts), 2.5, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(transientZero.reading?.displayWatts), 0.4, accuracy: 0.001)
    }

    func testTrackerSuppressesPermanentlyGatedPMGRChannelsWhileKeepingLiveGPU() throws {
        var tracker = IOReportPowerTracker()
        let gated = tracker.evaluate(
            samples: [
                IOReportEnergySample(channel: "CPU Energy", unit: "mJ", energy: 0),
                IOReportEnergySample(channel: "ANE0", unit: "mJ", energy: 0),
                IOReportEnergySample(channel: "DRAM0", unit: "mJ", energy: 0),
                IOReportEnergySample(channel: "GPU Energy", unit: "nJ", energy: 9_500_000_000)
            ],
            duration: 1.0,
            at: 10.0,
            sampledAt: Date(timeIntervalSince1970: 1_000)
        )

        XCTAssertFalse(tracker.hasObservedLivePMGR)
        XCTAssertTrue(gated.shouldAdvanceBaseline)
        XCTAssertNil(gated.reading?.cpuWatts)
        XCTAssertNil(gated.reading?.aneWatts)
        XCTAssertNil(gated.reading?.memoryWatts)
        XCTAssertEqual(try XCTUnwrap(gated.reading?.gpuWatts), 9.5, accuracy: 0.001)
    }

    func testTrackerExpiresCacheAndResetsBaselineAfterLongGap() {
        var tracker = IOReportPowerTracker()
        _ = tracker.evaluate(
            samples: [
                IOReportEnergySample(channel: "CPU Energy", unit: "mJ", energy: 5_000)
            ],
            duration: 1.0,
            at: 10.0
        )

        let afterWake = tracker.evaluate(
            samples: [
                IOReportEnergySample(channel: "CPU Energy", unit: "mJ", energy: 50_000)
            ],
            duration: 30.0,
            at: 40.0
        )

        XCTAssertTrue(afterWake.shouldAdvanceBaseline)
        XCTAssertNil(afterWake.reading)
    }
}
