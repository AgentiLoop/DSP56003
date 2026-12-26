import XCTest
@testable import DSP56003

final class PeripheralMoveTests: XCTestCase {
    private func machine(_ words: [UInt32]) -> DSP56K {
        var dsp = DSP56K()
        for (address, word) in words.enumerated() { dsp.writeWord(DSP56K.pMemory, UInt32(address), word) }
        dsp.launchNative(chipMode: 0)
        return dsp
    }

    func testImmediateRegisterAndControlTransfers() {
        var dsp = machine([0x08F4BE, 0x001113, 0x08443E, 0x08503E])
        dsp.executeInstruction()
        XCTAssertNil(dsp.executionFault)
        XCTAssertEqual(dsp.readWord(0, 0xFFFE), 0x1113)
        XCTAssertEqual(dsp.instructionCycles, 4)
        dsp.executeInstruction()
        XCTAssertEqual(dsp.registerBank[DSP56K.x0], 0x1113)
        XCTAssertEqual(dsp.instructionCycles, 4)
        dsp.executeInstruction()
        XCTAssertEqual(dsp.registerBank[DSP56K.r0], 0x1113)
        XCTAssertEqual(dsp.instructionCycles, 6)
    }

    func testMemoryFormsAndPostincrement() {
        for space in 0...2 {
            let form: UInt32 = space == 2 ? 0x40 : (space == 0 ? 0x80 : 0xC0)
            var dsp = machine([0x08D800 | form | 0x25, 0x087000 | form | 0x25, 0x90])
            dsp.writeRegister(DSP56K.r0, 0x80)
            dsp.writeWord(space, 0x80, 0xABCDEF)
            dsp.executeInstruction()
            XCTAssertNil(dsp.executionFault)
            XCTAssertEqual(dsp.readWord(0, 0xFFE5), 0xABCDEF)
            XCTAssertEqual(dsp.registerBank[DSP56K.r0], 0x81)
            XCTAssertEqual(dsp.instructionCycles, space == 2 ? 8 : 4)
            dsp.executeInstruction()
            XCTAssertNil(dsp.executionFault)
            XCTAssertEqual(dsp.readWord(space, 0x90), 0xABCDEF)
            XCTAssertEqual(dsp.instructionCycles, space == 2 ? 10 : 6)
        }
    }

    func testAccumulatorScalingLimitingAndExtensionByte() {
        for (scale, high) in [(UInt32(0), UInt32(0x400000)), (0x400, 0x800000), (0x800, 0x200000)] {
            var dsp = machine([0x08CE25, 0x08CA25])
            dsp.writeRegister(DSP56K.sr, scale)
            dsp.writeRegister(DSP56K.b1, high)
            dsp.writeRegister(DSP56K.a2, 0x80)
            dsp.executeInstruction()
            XCTAssertNil(dsp.executionFault)
            XCTAssertEqual(dsp.readWord(0, 0xFFE5), 0x800000)
            XCTAssertEqual(dsp.registerBank[DSP56K.sr] & 0xC0, 0xC0)
            dsp.executeInstruction()
            XCTAssertEqual(dsp.readWord(0, 0xFFE5), 0x80)
            XCTAssertEqual(dsp.registerBank[DSP56K.sr] & 0xC0, 0xC0)
        }
    }

    func testAccumulatorAndStatusDestinations() {
        var dsp = machine([0x084E25, 0x087925])
        dsp.writeWord(0, 0xFFE5, 0x800123)
        dsp.writeRegister(DSP56K.a0, 0xFFFFFF)
        dsp.executeInstruction()
        XCTAssertEqual(dsp.registerBank[DSP56K.a0], 0)
        XCTAssertEqual(dsp.registerBank[DSP56K.a1], 0x800123)
        XCTAssertEqual(dsp.registerBank[DSP56K.a2], 0xFF)
        dsp.writeWord(0, 0xFFE5, 0x55)
        dsp.executeInstruction()
        XCTAssertEqual(dsp.registerBank[DSP56K.sr], 0x55)
    }

    func testStackPushAndPop() {
        var dsp = machine([0x087C25, 0x08FC25])
        dsp.writeWord(0, 0xFFE5, 0x1234)
        dsp.executeInstruction()
        XCTAssertEqual(dsp.registerBank[DSP56K.sp], 1)
        XCTAssertEqual(dsp.registerBank[DSP56K.ssh], 0x1234)
        dsp.writeWord(0, 0xFFE5, 0)
        dsp.executeInstruction()
        XCTAssertEqual(dsp.registerBank[DSP56K.sp], 0)
        XCTAssertEqual(dsp.readWord(0, 0xFFE5), 0x1234)
    }

    func testRejectedOperandsDoNotConsumeHostData() {
        for opcode: UInt32 in [0x08402B, 0x0874AB, 0x08F46B, 0x0871AB] {
            var dsp = machine([opcode, 0x44])
            for (r, byte) in [(5, UInt8(0x12)), (6, 0x34), (7, 0x56)] { dsp.writeHI(byte, register: r) }
            dsp.executeInstruction()
            XCTAssertNotNil(dsp.executionFault)
            XCTAssertEqual(dsp.readWord(0, 0xFFE9) & 1, 1)
            XCTAssertEqual(dsp.readWord(0, 0xFFEB), 0x123456)
        }
    }
}
