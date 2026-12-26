import XCTest
import DSP56003

final class LogicalShiftTests: XCTestCase {
    func testLogicalShiftsPreserveOtherAccumulatorPartsAndUnchangedFlags() {
        // DSP56000UM A-144–147: only bits 47–24 shift; E/U/L/S are unchanged.
        for n in 0..<2 {
            for left in [false, true] {
                for original: UInt32 in [0, 1, 2, 0x444445, 0x400000, 0x800000, 0xFFFFFF] {
                    for flags: UInt32 in [0, 0xFF] {
                        var dsp = DSP56K()
                        dsp.writeWord(DSP56K.pMemory, 0, 0x200023 | UInt32(n << 3) | (left ? 0x10 : 0))
                        dsp.launch(chipMode: 0)
                        dsp.writeRegister(DSP56K.a0 + n, 0x828180)
                        dsp.writeRegister(DSP56K.a1 + n, original)
                        dsp.writeRegister(DSP56K.a2 + n, 0x37)
                        dsp.writeRegister(DSP56K.sr, 0x300 | flags)
                        let before = dsp.registerBank
                        let shifted = left ? (original << 1) & 0xFFFFFF : original >> 1
                        var expectedFlags = (0x300 | flags) & ~UInt32(15)
                        if shifted == 0 { expectedFlags |= 4 }
                        if shifted & 0x800000 != 0 { expectedFlags |= 8 }
                        if original & (left ? 0x800000 : 1) != 0 { expectedFlags |= 1 }
                        dsp.executeInstruction()
                        XCTAssertNil(dsp.executionFault)
                        for r in 0..<64 {
                            let expected = r == DSP56K.sr ? expectedFlags : (r == DSP56K.a1 + n ? shifted : before[r])
                            XCTAssertEqual(dsp.registerBank[r], expected)
                        }
                        XCTAssertEqual(dsp.programCounter, 1)
                        XCTAssertEqual(dsp.instructionCycles, 2)
                    }
                }
            }
        }
    }

    func testLogicalShiftParallelMoveUsesOriginalAccumulator() {
        var dsp = DSP56K()
        dsp.writeWord(DSP56K.pMemory, 0, 0x218423) // LSR A A1,X0
        dsp.launch(chipMode: 0)
        dsp.writeRegister(DSP56K.a1, 0x444445)
        dsp.executeInstruction()
        XCTAssertNil(dsp.executionFault)
        XCTAssertEqual(dsp.registerBank[DSP56K.a1], 0x222222)
        XCTAssertEqual(dsp.registerBank[DSP56K.x0], 0x444445)
        XCTAssertEqual(dsp.registerBank[DSP56K.sr] & 15, 1)
    }
}
