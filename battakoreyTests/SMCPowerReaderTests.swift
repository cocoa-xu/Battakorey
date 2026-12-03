import XCTest
@testable import battakorey

final class SMCPowerReaderTests: XCTestCase {
    func testDecodesLittleEndianFloatPayload() throws {
        let bits = Float(42.25).bitPattern.littleEndian
        let bytes = withUnsafeBytes(of: bits) { Array($0) }

        XCTAssertEqual(try XCTUnwrap(SMCPowerReader.decodeFloat(bytes)), 42.25, accuracy: 0.001)
    }

    func testRejectsInvalidFloatPayloads() {
        XCTAssertNil(SMCPowerReader.decodeFloat([0, 1, 2]))
        XCTAssertNil(SMCPowerReader.decodeFloat([0, 0, 128, 127]))
    }

    func testDecodesTypedIntegerAndFixedPointPayloads() throws {
        XCTAssertEqual(try XCTUnwrap(SMCPowerReader.decode([0x12, 0x34], type: "ui16")), 4_660)
        XCTAssertEqual(try XCTUnwrap(SMCPowerReader.decode([0xff, 0x00], type: "si16")), -256)
        XCTAssertEqual(try XCTUnwrap(SMCPowerReader.decode([0x19, 0x80], type: "sp78")), 25.5)
        XCTAssertEqual(try XCTUnwrap(SMCPowerReader.decode([0xff, 0x80], type: "sp78")), -0.5)
        XCTAssertEqual(try XCTUnwrap(SMCPowerReader.decode([0x00, 0x06], type: "fpe2")), 1.5)
        XCTAssertNil(SMCPowerReader.decode([0, 1], type: "ch8*"))
    }

    func testDecodesIOFixedAnd64BitIntegerPayloads() throws {
        let positiveRaw = Int64(25 * 65_536 + 32_768).littleEndian
        let positiveBytes = withUnsafeBytes(of: positiveRaw) { Array($0) }
        let negativeRaw = Int64(-12 * 65_536 - 16_384).littleEndian
        let negativeBytes = withUnsafeBytes(of: negativeRaw) { Array($0) }

        XCTAssertEqual(try XCTUnwrap(SMCPowerReader.decode(positiveBytes, type: "ioft")), 25.5, accuracy: 0.000_1)
        XCTAssertEqual(try XCTUnwrap(SMCPowerReader.decode(negativeBytes, type: "ioft")), -12.25, accuracy: 0.000_1)
        XCTAssertNil(SMCPowerReader.decode([0x00, 0x01, 0x02, 0x03], type: "ioft"))

        XCTAssertEqual(
            try XCTUnwrap(SMCPowerReader.decode([0x00, 0x00, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00], type: "ui64")),
            65_536
        )
        XCTAssertEqual(
            try XCTUnwrap(SMCPowerReader.decode([0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x00], type: "si64")),
            -256
        )
    }

    func testEncodesFourCharacterSMCKeys() {
        let nonByteKey = String(repeating: "\u{0100}", count: 4)

        XCTAssertEqual(SMCPowerReader.fourCC("PPBR"), 0x50504252)
        XCTAssertEqual(SMCPowerReader.fourCC("PSTR"), 0x50535452)
        XCTAssertEqual(SMCPowerReader.fourCC("PD0R"), 0x50443052)
        XCTAssertEqual(SMCPowerReader.fourCC("TB0T"), 0x54423054)
        XCTAssertNil(SMCPowerReader.fourCC("PPB"))
        XCTAssertNil(SMCPowerReader.fourCC(nonByteKey))
    }
}
