import XCTest
import DSP56003

/// Expected values are the worked examples and definitions of the DSP56000 Family Manual.
final class InstructionCoverageTests: XCTestCase {
    private func machine(_ words: [UInt32]) -> DSP56K {
        var dsp = DSP56K()
        for (i, word) in words.enumerated() { dsp.writeWord(DSP56K.pMemory, UInt32(i), word) }
        dsp.launch(chipMode: 0)
        return dsp
    }

    private func set(_ dsp: inout DSP56K, _ n: Int, _ value: UInt64) {
        dsp.writeRegister(DSP56K.a2 + n, UInt32(value >> 48) & 0xFF)
        dsp.writeRegister(DSP56K.a1 + n, UInt32(value >> 24) & 0xFFFFFF)
        dsp.writeRegister(DSP56K.a0 + n, UInt32(value & 0xFFFFFF))
    }

    private func get(_ dsp: DSP56K, _ n: Int) -> UInt64 {
        UInt64(dsp.registerBank[DSP56K.a2 + n]) << 48 | UInt64(dsp.registerBank[DSP56K.a1 + n]) << 24
            | UInt64(dsp.registerBank[DSP56K.a0 + n])
    }

    private func flags(_ dsp: DSP56K) -> UInt32 { dsp.registerBank[DSP56K.sr] & 0xFF }

    func testShiftedAddAndSubtractManualExamples() {
        // A-28 ADDL A,B; A-30 ADDR B,A; A-280 SUBR B,A.
        for (word, a, b, n, expected): (UInt32, UInt64, UInt64, Int, UInt64) in [
            (0x20001A, 0x00_000000_000123, 0x00_005000_000000, 1, 0x00_00A000_000123),
            (0x200002, 0x80_000000_2468AC, 0x00_013570_000000, 0, 0xC0_013570_123456),
            (0x200006, 0x80_000000_2468AC, 0x00_000000_123456, 0, 0xC0_000000_000000)
        ] {
            var dsp = machine([word])
            set(&dsp, 0, a); set(&dsp, 1, b)
            dsp.executeInstruction()
            XCTAssertNil(dsp.executionFault)
            XCTAssertEqual(get(dsp, n), expected)
            XCTAssertEqual(get(dsp, 1 - n), n == 0 ? b : a)
        }
    }

    func testADDLOverflowsWhenTheShiftChangesTheSign() {
        var dsp = machine([0x200012])
        set(&dsp, 0, 0x40_000000_000000)
        dsp.executeInstruction()
        XCTAssertEqual(get(dsp, 0), 0x80_000000_000000)
        XCTAssertEqual(flags(dsp) & 0x42, 0x42)
    }

    func testLongCarryChainsManualExamples() {
        // A-24: ADD X,A; ADC Y,B. A-270: SUB X,A; SBC Y,B.
        for (first, second, a, b, resultA, resultB): (UInt32, UInt32, UInt64, UInt64, UInt64, UInt64) in [
            (0x200020, 0x200039, 0xFF_800000_000000, 1, 0xFF_000000_000000, 3),
            (0x200024, 0x20003D, 0, 3, 0x00_800000_000000, 1)
        ] {
            var dsp = machine([first, second])
            set(&dsp, 0, a); set(&dsp, 1, b)
            dsp.writeRegister(DSP56K.x1, 0x800000); dsp.writeRegister(DSP56K.y0, 1)
            dsp.executeInstruction()
            XCTAssertEqual(flags(dsp) & 1, 1)
            dsp.executeInstruction()
            XCTAssertNil(dsp.executionFault)
            XCTAssertEqual(get(dsp, 0), resultA)
            XCTAssertEqual(get(dsp, 1), resultB)
            XCTAssertEqual(flags(dsp) & 1, 0)
        }
    }

    func testRNDManualCasesAndScaling() {
        for (scaling, a, expected): (UInt32, UInt64, UInt64) in [
            (0, 0x00_123456_789ABC, 0x00_123456_000000), (0, 0x00_123456_800000, 0x00_123456_000000),
            (0, 0x00_123455_800000, 0x00_123456_000000), (0x400, 0x00_000001_000000, 0),
            (0x400, 0x00_000003_000000, 0x00_000004_000000), (0x800, 0x00_000000_C00000, 0x00_000001_000000)
        ] {
            var dsp = machine([0x200011])
            dsp.writeRegister(DSP56K.sr, scaling); set(&dsp, 0, a)
            dsp.executeInstruction()
            XCTAssertNil(dsp.executionFault)
            XCTAssertEqual(get(dsp, 0), expected)
        }
    }

    func testMACRRoundsInScalingModes() {
        // MACR X0,Y0,A with a zero product rounds A itself.
        var dsp = machine([0x2000D3])
        dsp.writeRegister(DSP56K.sr, 0x400); set(&dsp, 0, 0x00_000003_000000)
        dsp.writeRegister(DSP56K.x0, 0); dsp.writeRegister(DSP56K.y0, 0)
        dsp.executeInstruction()
        XCTAssertNil(dsp.executionFault)
        XCTAssertEqual(get(dsp, 0), 0x00_000004_000000)
    }

    func testComplementAndRotatesChangeOnlyTheMiddleWord() {
        for (word, n, carry, value, expected, flag): (UInt32, Int, UInt32, UInt64, UInt64, UInt32) in [
            (0x200017, 0, 1, 0x00_123456_789ABC, 0x00_EDCBA9_789ABC, 9),
            (0x200037, 0, 1, 0, 0x00_000001_000000, 0),
            (0x20002F, 1, 0, 0x00_000001_222222, 0x00_000000_222222, 5),
            (0x200027, 0, 1, 0x00_000000_000000, 0x00_800000_000000, 8)
        ] {
            var dsp = machine([word])
            dsp.writeRegister(DSP56K.sr, carry | 2); set(&dsp, n, value)
            dsp.executeInstruction()
            XCTAssertNil(dsp.executionFault)
            XCTAssertEqual(get(dsp, n), expected)
            XCTAssertEqual(flags(dsp) & 15, flag)
        }
    }

    func testTransferConditionally() {
        // Every source with GT true (Z=0, N=V) and false (Z=1); flags never change.
        for (field, source): (UInt32, Int) in [(0, -1), (4, DSP56K.x0), (5, DSP56K.y0), (6, DSP56K.x1), (7, DSP56K.y1)] {
            for n in 0..<2 {
                for taken in [true, false] {
                    var dsp = machine([0x037000 | (3 << 8) | (field << 4) | UInt32(n << 3) | 5])
                    set(&dsp, n, 0x11_222222_333333); set(&dsp, 1 - n, 0x81_234567_89ABCD)
                    if source >= 0 { dsp.writeRegister(source, 0x923456) }
                    dsp.writeRegister(DSP56K.r0 + 3, 0x1234)
                    dsp.writeRegister(DSP56K.r0 + 5, 0x5678)
                    dsp.writeRegister(DSP56K.sr, taken ? 0x51 : 0x55)
                    dsp.executeInstruction()
                    XCTAssertNil(dsp.executionFault)
                    let moved: UInt64 = source < 0 ? 0x81_234567_89ABCD : 0xFF_923456_000000
                    XCTAssertEqual(get(dsp, n), taken ? moved : 0x11_222222_333333)
                    XCTAssertEqual(dsp.registerBank[DSP56K.r0 + 5], taken ? 0x1234 : 0x5678)
                    XCTAssertEqual(flags(dsp), taken ? 0x51 : 0x55)
                    XCTAssertEqual(dsp.instructionCycles, 2)
                }
            }
        }
    }

    func testMusicKitTransferWord() {
        var dsp = machine([0x029048]) // TLT X0,B
        dsp.writeRegister(DSP56K.x0, 0x400000); dsp.writeRegister(DSP56K.sr, DSP56K.negativeFlag)
        dsp.executeInstruction()
        XCTAssertNil(dsp.executionFault)
        XCTAssertEqual(get(dsp, 1), 0x00_400000_000000)
    }

    func testTFRKeepsConditionCodesAndNEGKeepsCarry() {
        var dsp = machine([0x200041, 0x200036]) // TFR X0,A; NEG A
        dsp.writeRegister(DSP56K.x0, 0x100000); dsp.writeRegister(DSP56K.sr, 0x0E)
        dsp.executeInstruction()
        XCTAssertEqual(flags(dsp), 0x0E)
        dsp.executeInstruction()
        XCTAssertEqual(get(dsp, 0), 0xFF_F00000_000000)
        XCTAssertEqual(flags(dsp) & 1, 0)
    }

    func testReverseCarryRetracesItsStepsBackwards() {
        var dsp = machine([UInt32](repeating: 0x204800, count: 8) + [UInt32](repeating: 0x204000, count: 8))
        dsp.writeRegister(DSP56K.m0, 0); dsp.writeRegister(DSP56K.n0, 4); dsp.writeRegister(DSP56K.r0, 0x40)
        var seen: [UInt32] = [0x40]
        for _ in 0..<16 { dsp.executeInstruction(); seen.append(dsp.registerBank[DSP56K.r0]) }
        XCTAssertEqual(Array(seen[0..<8]).map { $0 - 0x40 }, [0, 4, 2, 6, 1, 5, 3, 7])
        XCTAssertEqual(Array(seen[8...]), Array(seen[...8].reversed()))
    }

    func testCallEndingAtTheLoopEndReturnsToTheRightPlace() {
        // DO #count,$4; JSR >$6; NOP; NOP; RTS: the call's second word is at LA.
        for count in 1...3 {
            var dsp = machine([0x060080 | UInt32(count << 8), 3, 0x0BF080, 6, 0, 0, 0x0C])
            dsp.executeInstruction()
            for pass in 1...count {
                dsp.executeInstruction()
                XCTAssertEqual(dsp.programCounter, 6)
                dsp.executeInstruction()
                XCTAssertEqual(dsp.programCounter, pass == count ? 4 : 2)
            }
            XCTAssertNil(dsp.executionFault)
            XCTAssertEqual(dsp.registerBank[DSP56K.sp], 0)
            XCTAssertEqual(dsp.registerBank[DSP56K.sr] & DSP56K.loopFlag, 0)
        }
    }

    func testImmediateControlDestinations() {
        // A-34, A-248: EE = 00 MR, 01 CCR, 10 OMR.
        var dsp = machine([0x0004F8, 0x00FBB8, 0x0031F9, 0x00FEB9, 0x0004FA, 0x00FBBA])
        dsp.writeRegister(DSP56K.sr, 0x300)
        for (sr, omr): (UInt32, UInt32) in [(0x700, 0), (0x300, 0), (0x331, 0), (0x330, 0), (0x330, 4), (0x330, 0)] {
            dsp.executeInstruction()
            XCTAssertEqual(dsp.registerBank[DSP56K.sr], sr)
            XCTAssertEqual(dsp.registerBank[DSP56K.omr], omr)
        }
        XCTAssertNil(dsp.executionFault)
    }
}
