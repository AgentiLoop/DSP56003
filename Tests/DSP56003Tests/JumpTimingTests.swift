import XCTest
@testable import DSP56003

final class JumpTimingTests: XCTestCase {
    func testEffectiveAddressJumpAndCallTiming() {
        // DSP56000UM Tables A-11/A-13: 4 clocks plus 2 for indexed,
        // predecrement, or absolute-long addressing, taken or not taken.
        for field: UInt32 in [0, 8, 16, 24, 32, 40, 48, 56] {
            for call: UInt32 in [0, 0x10000] {
                for condition: UInt32 in [0x80, 0xA0, 0xA8] {
                    var dsp = DSP56K()
                    dsp.writeWord(DSP56K.pMemory, 0, 0x0AC000 | call | (field << 8) | condition)
                    dsp.writeWord(DSP56K.pMemory, 1, 0x40)
                    dsp.launch(chipMode: 0)
                    dsp.registerBank[DSP56K.r0] = 32
                    dsp.registerBank[DSP56K.n0] = 4
                    let target: UInt32 = field == 40 ? 36 : (field == 48 ? 0x40 : (field == 56 ? 31 : 32))
                    let next: UInt32 = field == 48 ? 2 : 1
                    let taken = condition != 0xA8
                    dsp.executeInstruction()
                    XCTAssertNil(dsp.executionFault)
                    XCTAssertEqual(dsp.instructionCycles, field >= 40 ? 6 : 4,
                                   "field=\(field) call=\(call) condition=\(condition)")
                    XCTAssertEqual(dsp.programCounter, taken ? target : next)
                    XCTAssertEqual(dsp.registerBank[DSP56K.sp], taken && call != 0 ? 1 : 0)
                    if taken && call != 0 { XCTAssertEqual(dsp.registerBank[DSP56K.ssh], next) }
                }
            }
        }
    }

    func testShortJumpAndCallTiming() {
        for word: UInt32 in [0x0C0040, 0x0D0040, 0x0E0040, 0x0F0040, 0x0E8040, 0x0F8040] {
            var dsp = DSP56K()
            dsp.writeWord(DSP56K.pMemory, 0, word)
            dsp.launch(chipMode: 0)
            dsp.executeInstruction()
            XCTAssertNil(dsp.executionFault)
            XCTAssertEqual(dsp.instructionCycles, 4)
            XCTAssertEqual(dsp.programCounter, word & 0x8000 == 0 ? 0x40 : 1)
        }
    }

    func testLongJumpSplitClockBudget() {
        var whole = DSP56K()
        whole.writeWord(DSP56K.pMemory, 0, 0x0AF080)
        whole.writeWord(DSP56K.pMemory, 1, 0x40)
        whole.launch(chipMode: 0)
        var split = whole
        whole.tick(clocks: 6)
        for _ in 0..<6 { split.tick(clocks: 1) }
        XCTAssertEqual(whole.programCounter, 0x40)
        XCTAssertEqual(split.programCounter, whole.programCounter)
        whole.tick(clocks: 2)
        split.tick(clocks: 1)
        split.tick(clocks: 1)
        XCTAssertEqual(whole.programCounter, 0x41)
        XCTAssertEqual(split.programCounter, whole.programCounter)
    }
}
