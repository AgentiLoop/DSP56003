import XCTest
import DSP56003

final class ShiftSubtractTests: XCTestCase {
    private func setAccumulator(_ dsp: inout DSP56K, _ n: Int, _ bits: UInt64) {
        dsp.writeRegister(DSP56K.a0 + n, UInt32(truncatingIfNeeded: bits))
        dsp.writeRegister(DSP56K.a1 + n, UInt32(truncatingIfNeeded: bits >> 24))
        dsp.writeRegister(DSP56K.a2 + n, UInt32(truncatingIfNeeded: bits >> 48))
    }

    func testSUBLResultsAndFlagsForBothAccumulators() {
        let cases: [(UInt64, UInt64, UInt64, UInt32)] = [
            (0x005000000000, 0x004000000000, 0x006000000000, 0),
            (1, 3, 0xFFFFFFFFFFFFFF, 9),
            (3, 6, 0, 4),
            (0x40000000000000, 0, 0x80000000000000, 0x4A),
            (0x40000000000000, 1, 0x7FFFFFFFFFFFFF, 0x42),
            (0x20000000000000, 0xC0000000000000, 0x80000000000000, 0x4B),
            (0xC0000000000000, 0, 0x80000000000000, 8),
            (0x80000000000000, 0, 0, 0x46)
        ]
        for n in 0...1 {
            for (destination, source, expected, flags) in cases {
                var dsp = DSP56K()
                dsp.writeWord(DSP56K.pMemory, 0, 0x200016 | UInt32(n << 3))
                dsp.launch(chipMode: 0)
                setAccumulator(&dsp, n, destination)
                setAccumulator(&dsp, 1 - n, source)
                dsp.executeInstruction()
                XCTAssertNil(dsp.executionFault)
                XCTAssertEqual(dsp.registerBank[DSP56K.a0 + n], UInt32(truncatingIfNeeded: expected) & 0xFFFFFF)
                XCTAssertEqual(dsp.registerBank[DSP56K.a1 + n], UInt32(truncatingIfNeeded: expected >> 24) & 0xFFFFFF)
                XCTAssertEqual(dsp.registerBank[DSP56K.a2 + n], UInt32(expected >> 48))
                XCTAssertEqual(dsp.registerBank[DSP56K.sr] & 0x4F, flags)
                XCTAssertEqual(dsp.registerBank[DSP56K.a0 + 1 - n], UInt32(truncatingIfNeeded: source) & 0xFFFFFF)
                XCTAssertEqual(dsp.registerBank[DSP56K.a1 + 1 - n], UInt32(truncatingIfNeeded: source >> 24) & 0xFFFFFF)
                XCTAssertEqual(dsp.instructionCycles, 2)
            }
        }
    }

    func testGuestSUBLUsesOldBWhileLoadingBAndStoringIt() {
        var dsp = DSP56K()
        dsp.writeWord(DSP56K.pMemory, 0, 0x8F8016)
        dsp.writeWord(DSP56K.xMemory, 7, 0x123456)
        dsp.writeRegister(DSP56K.r0, 7)
        dsp.writeRegister(DSP56K.r0 + 4, 8)
        dsp.writeRegister(DSP56K.a, 0x5000)
        dsp.writeRegister(DSP56K.b, 0x4000)
        dsp.launch(chipMode: 0)
        dsp.executeInstruction()
        XCTAssertNil(dsp.executionFault)
        XCTAssertEqual(dsp.registerBank[DSP56K.a1], 0x6000)
        XCTAssertEqual(dsp.registerBank[DSP56K.b1], 0x123456)
        XCTAssertEqual(dsp.readWord(DSP56K.yMemory, 8), 0x4000)
    }
}
