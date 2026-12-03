import XCTest
@testable import battakorey

final class GPUPowerReaderTests: XCTestCase {
    func testDecodesFilteredPowerAndPowerLimits() throws {
        let sampledAt = Date(timeIntervalSince1970: 1_000)
        let reading = try XCTUnwrap(GPUPowerDecoder.reading(
            from: [
                "GetFilteredGPUPower": 18_420,
                "GetMaxGPUAbsolutePower": 140_000,
                "GetGPUMaxPower": 160_000
            ],
            sampledAt: sampledAt
        ))

        XCTAssertEqual(try XCTUnwrap(reading.filteredWatts), 18.42, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(reading.absoluteLimitWatts), 140, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(reading.maximumPowerWatts), 160, accuracy: 0.001)
        XCTAssertEqual(reading.filteredPower?.source, .gpuAccelerator)
        XCTAssertEqual(reading.filteredPower?.kind, .estimated)
        XCTAssertEqual(reading.filteredPower?.domain, .component)
        XCTAssertEqual(try XCTUnwrap(reading.powerLimit?.value), 140, accuracy: 0.001)
        XCTAssertEqual(reading.powerLimit?.kind, .rated)
    }

    func testFallsBackToMaximumPowerWhenAbsoluteLimitIsAbsent() throws {
        let reading = try XCTUnwrap(GPUPowerDecoder.reading(
            from: [
                "GetGPUMaxPower": 85_500
            ]
        ))

        XCTAssertNil(reading.filteredWatts)
        XCTAssertNil(reading.absoluteLimitWatts)
        XCTAssertEqual(try XCTUnwrap(reading.powerLimit?.value), 85.5, accuracy: 0.001)
    }

    func testReturnsNilWhenAcceleratorPropertiesAreUnavailableOrInvalid() {
        XCTAssertNil(GPUPowerDecoder.reading(from: [:]))
        XCTAssertNil(GPUPowerDecoder.reading(from: [
            "GetFilteredGPUPower": -100,
            "GetMaxGPUAbsolutePower": 0,
            "GetGPUMaxPower": 900_000
        ]))
        XCTAssertNil(GPUPowerDecoder.reading(from: [
            "GetFilteredGPUPower": "invalid"
        ]))
    }
}
