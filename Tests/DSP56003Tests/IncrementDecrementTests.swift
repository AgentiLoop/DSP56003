import XCTest
import DSP56003

final class IncrementDecrementTests: XCTestCase {
    private func machine(_ words: [UInt32]) -> DSP56K {
        var dsp = DSP56K()
        for (address, word) in words.enumerated() {
            dsp.writeWord(DSP56K.pMemory, UInt32(address), word)
        }
        dsp.launchNative(chipMode: 0)
        return dsp
    }

    private func setAccumulator(_ dsp: inout DSP56K, _ n: Int, _ bits: UInt64) {
        dsp.writeRegister(DSP56K.a0 + n, UInt32(truncatingIfNeeded: bits) & 0xFFFFFF)
        dsp.writeRegister(DSP56K.a1 + n, UInt32(truncatingIfNeeded: bits >> 24) & 0xFFFFFF)
        dsp.writeRegister(DSP56K.a2 + n, UInt32(bits >> 48) & 0xFF)
    }

    private func accumulator(_ dsp: DSP56K, _ n: Int) -> UInt64 {
        UInt64(dsp.registerBank[DSP56K.a2 + n]) << 48 |
        UInt64(dsp.registerBank[DSP56K.a1 + n]) << 24 |
        UInt64(dsp.registerBank[DSP56K.a0 + n])
    }

    func testResultsAndFlagsForBothAccumulators() {
        // DSP56000UM A-80–81 and A-104–105. Explicit 56-bit boundary vectors.
        let vectors: [(UInt32, UInt64, UInt64, UInt32)] = [
            (0x08, 0, 1, 0x10),
            (0x08, 0xFFFFFF, 0x1000000, 0x10),
            (0x08, 0xFFFFFFFFFFFF, 0x1000000000000, 0x30),
            (0x08, 0xFFFFFFFFFFFFFF, 0, 0x15),
            (0x08, 0x7FFFFFFFFFFFFF, 0x80000000000000, 0x7A),
            (0x08, 0x80000000000000, 0x80000000000001, 0x38),
            (0x0A, 0, 0xFFFFFFFFFFFFFF, 0x19),
            (0x0A, 1, 0, 0x14),
            (0x0A, 0x1000000, 0xFFFFFF, 0x10),
            (0x0A, 0x1000000000000, 0xFFFFFFFFFFFF, 0x30),
            (0x0A, 0x80000000000000, 0x7FFFFFFFFFFFFF, 0x72),
            (0x0A, 0xFFFFFFFFFFFFFF, 0xFFFFFFFFFFFFFE, 0x18)
        ]
        for n in 0..<2 {
            for (opcode, before, expected, flags) in vectors {
                for sticky: UInt32 in [0, 0x40] {
                    var dsp = machine([opcode | UInt32(n)])
                    setAccumulator(&dsp, n, before)
                    setAccumulator(&dsp, 1 - n, 0x123456789ABCDE)
                    dsp.writeRegister(DSP56K.sr, 0x380 | sticky | 0x3F)
                    dsp.executeInstruction()
                    XCTAssertNil(dsp.executionFault)
                    XCTAssertEqual(accumulator(dsp, n), expected)
                    XCTAssertEqual(accumulator(dsp, 1 - n), 0x123456789ABCDE)
                    XCTAssertEqual(dsp.registerBank[DSP56K.sr], 0x380 | sticky | flags)
                    XCTAssertEqual(dsp.programCounter, 1)
                    XCTAssertEqual(dsp.instructionCycles, 2)
                }
            }
        }
    }

    func testScalingChangesFlagsNotIncrementPosition() {
        for n in 0..<2 {
            for (scale, flags): (UInt32, UInt32) in [(0, 0), (0x400, 0x10), (0x800, 0x20)] {
                var dsp = machine([0x08 | UInt32(n), 0x0A | UInt32(n)])
                setAccumulator(&dsp, n, 0x00400000000000)
                dsp.writeRegister(DSP56K.sr, 0x300 | scale)
                dsp.executeInstruction()
                XCTAssertNil(dsp.executionFault)
                XCTAssertEqual(accumulator(dsp, n), 0x00400000000001)
                XCTAssertEqual(dsp.registerBank[DSP56K.sr], 0x300 | scale | flags)
                dsp.executeInstruction()
                XCTAssertEqual(accumulator(dsp, n), 0x00400000000000)
                XCTAssertEqual(dsp.registerBank[DSP56K.sr], 0x300 | scale | flags)
            }
        }
    }

    func testRepeatAndSplitClockBudgets() {
        for opcode: UInt32 in [0x08, 0x09, 0x0A, 0x0B] {
            var whole = machine([0x0603A0, opcode, 0x86])
            var split = whole
            whole.tick(clocks: 10)
            for _ in 0..<10 { split.tick(clocks: 1) }
            XCTAssertNil(whole.executionFault)
            XCTAssertEqual(whole.registerBank, split.registerBank)
            XCTAssertEqual(whole.programCounter, 2)
            XCTAssertEqual(split.programCounter, 2)
            XCTAssertEqual(accumulator(whole, Int(opcode & 1)), opcode & 2 == 0 ? 3 : 0xFFFFFFFFFFFFFD)
        }
    }
}
