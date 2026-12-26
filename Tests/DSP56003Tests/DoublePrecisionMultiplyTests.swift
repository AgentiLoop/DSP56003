import XCTest
import DSP56003

final class DoublePrecisionMultiplyTests: XCTestCase {
    private func machine(_ words: [UInt32]) -> DSP56K {
        var dsp = DSP56K()
        for (i, word) in words.enumerated() { dsp.writeWord(DSP56K.pMemory, UInt32(i), word) }
        dsp.launchNative(chipMode: 0)
        return dsp
    }

    private func bits(_ dsp: DSP56K, _ n: Int) -> UInt64 {
        UInt64(dsp.registerBank[DSP56K.a2 + n]) << 48 |
        UInt64(dsp.registerBank[DSP56K.a1 + n]) << 24 |
        UInt64(dsp.registerBank[DSP56K.a0 + n])
    }

    func testFullProductsWithParallelStoresForBothAccumulators() {
        // Figure 3-11, independent 128-bit whole-product oracle.
        let operands: [Int64] = [0, 1, -1, 0x7FFFFF, 0x800000, 0xFFFFFF,
            0x1000000, -0x1000001, 0x123456ABCDEF, -0x123456ABCDEF,
            0x7FFFFFFFFFFF, -0x800000000000]
        for n in 0..<2 {
            for x in operands {
                for y in operands {
                    let a = UInt32(n << 3), r = UInt32(n << 16)
                    var dsp = machine([0x0040F8, 0, 0x2000D0 | a,
                        0x5820E2 | r | a, 0x2000C2 | a, 0x5021F2 | r | a])
                    dsp.writeRegister(DSP56K.x0, UInt32(truncatingIfNeeded: x))
                    dsp.writeRegister(DSP56K.x1, UInt32(truncatingIfNeeded: x >> 24))
                    dsp.writeRegister(DSP56K.y0, UInt32(truncatingIfNeeded: y))
                    dsp.writeRegister(DSP56K.y1, UInt32(truncatingIfNeeded: y >> 24))
                    for _ in 0..<6 { dsp.executeInstruction() }
                    let expected = (x * 2).multipliedFullWidth(by: y)
                    XCTAssertNil(dsp.executionFault)
                    XCTAssertEqual(dsp.readWord(DSP56K.yMemory, 0x20), UInt32(truncatingIfNeeded: expected.low) & 0xFFFFFF)
                    XCTAssertEqual(dsp.readWord(DSP56K.xMemory, 0x21), UInt32(truncatingIfNeeded: expected.low >> 24) & 0xFFFFFF)
                    XCTAssertEqual(bits(dsp, n), ((expected.low >> 48) | (UInt64(bitPattern: expected.high) << 16)) & 0xFFFFFFFFFFFFFF)
                    XCTAssertEqual(bits(dsp, 1 - n), 0)
                    XCTAssertEqual(dsp.programCounter, 6)
                }
            }
        }
    }

    func testSingleTimesDoubleProducts() {
        // Figure 3-12 initializes accumulator and Y0 to zero.
        for n in 0..<2 {
            for x: Int64 in [-0x800000000000, -1, 0, 0xABCDEF, 0x7FFFFFFFFFFF] {
                for y: Int64 in [-0x800000, -1, 0, 1, 0x7FFFFF] {
                    let a = UInt32(n << 3)
                    var dsp = machine([0x2000C2 | a, 0x5020F2 | UInt32(n << 16) | a])
                    dsp.writeRegister(DSP56K.sr, 0x4300)
                    dsp.writeRegister(DSP56K.x0, UInt32(truncatingIfNeeded: x))
                    dsp.writeRegister(DSP56K.x1, UInt32(truncatingIfNeeded: x >> 24))
                    dsp.writeRegister(DSP56K.y1, UInt32(truncatingIfNeeded: y))
                    dsp.executeInstruction(); dsp.executeInstruction()
                    let expected = (x * 2).multipliedFullWidth(by: y)
                    XCTAssertNil(dsp.executionFault)
                    XCTAssertEqual(dsp.readWord(DSP56K.xMemory, 0x20), UInt32(truncatingIfNeeded: expected.low) & 0xFFFFFF)
                    XCTAssertEqual(bits(dsp, n), ((expected.low >> 24) | (UInt64(bitPattern: expected.high) << 40)) & 0xFFFFFFFFFFFFFF)
                }
            }
        }
    }

    func testOtherALUOperationsAreNOPsButParallelMovesExecute() {
        for op: UInt32 in 0..<256 where ![0xD0, 0xD8, 0xE2, 0xEA, 0xC2, 0xCA, 0xF2, 0xFA].contains(op) {
            var dsp = machine([0x200000 | op])
            dsp.writeRegister(DSP56K.a1, 0x123456)
            dsp.writeRegister(DSP56K.sr, 0x437F)
            let before = dsp.registerBank
            dsp.executeInstruction()
            XCTAssertNil(dsp.executionFault)
            XCTAssertEqual(dsp.registerBank, before)
        }
        for word: UInt32 in [0x08, 0x09, 0x0A, 0x0B, 0x018040, 0x01D815, 0x0101D0, 0x0101D1, 0x0101D2, 0x0101D3] {
            var dsp = machine([word])
            dsp.writeRegister(DSP56K.sr, 0x437F)
            let before = dsp.registerBank
            dsp.executeInstruction()
            XCTAssertNil(dsp.executionFault)
            XCTAssertEqual(dsp.registerBank, before)
        }
        var dsp = machine([0x240113]) // CLR is suppressed; MOVE #1,X0 still executes.
        dsp.writeRegister(DSP56K.a0, 7)
        dsp.writeRegister(DSP56K.sr, 0x4300)
        dsp.executeInstruction()
        XCTAssertNil(dsp.executionFault)
        XCTAssertEqual(dsp.registerBank[DSP56K.x0], 0x10000)
        XCTAssertEqual(bits(dsp, 0), 7)
    }

    func testModeEntryAndExitHaveOneInstructionDelay() {
        var dsp = machine([0x0040F8, 0x08, 0x08, 0x00BFB8, 0x08, 0x08])
        let expected: [UInt64] = [0, 1, 1, 1, 1, 2]
        for value in expected {
            dsp.executeInstruction()
            XCTAssertNil(dsp.executionFault)
            XCTAssertEqual(bits(dsp, 0), value)
        }
        XCTAssertEqual(dsp.registerBank[DSP56K.sr] & 0x4000, 0)
    }

    func testRepeatedLowProductsAndSplitBudgets() {
        var whole = machine([0x0040F8, 0, 0x0603A0, 0x2000C2, 0x00BFB8, 0, 0x200])
        whole.writeRegister(DSP56K.x0, 0xFFFFFF)
        whole.writeRegister(DSP56K.y1, 0xFFFFFF)
        var split = whole
        whole.tick(clocks: 24)
        for _ in 0..<24 { split.tick(clocks: 1) }
        XCTAssertNil(whole.executionFault)
        XCTAssertTrue(whole.debugHalted)
        XCTAssertEqual(bits(whole, 0), UInt64(bitPattern: -6 * 0xFFFFFF) & 0xFFFFFFFFFFFFFF)
        XCTAssertEqual(whole.registerBank, split.registerBank)
        XCTAssertEqual(whole.programCounter, split.programCounter)
        XCTAssertEqual(whole.compiledWords, 0)
    }
}
