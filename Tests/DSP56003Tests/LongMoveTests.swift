import XCTest
import DSP56003

final class LongMoveTests: XCTestCase {
    private func machine(_ pair: Int, loading: Bool, field: UInt32 = 7, effective: Bool = false, operation: UInt32 = 0) -> DSP56K {
        var dsp = DSP56K()
        let selector = UInt32((pair & 3) << 16 | (pair & 4) << 17)
        dsp.writeWord(DSP56K.pMemory, 0, 0x400000 | selector | (loading ? 0x8000 : 0) | (effective ? 0x4000 : 0) | (field << 8) | operation)
        dsp.launch(chipMode: 0)
        return dsp
    }

    func testEveryPairLoadsWithCorrectExtensionAndZeroing() {
        for pair in 0..<8 {
            var dsp = machine(pair, loading: true)
            for r in 4...13 { dsp.writeRegister(r, 0x123456) }
            dsp.writeWord(DSP56K.xMemory, 7, 0xABCDEF)
            dsp.writeWord(DSP56K.yMemory, 7, 0x654321)
            var expected = dsp.registerBank
            switch pair {
            case 0, 1, 4, 5:
                let n = pair & 1
                expected[DSP56K.a1 + n] = 0xABCDEF
                expected[DSP56K.a0 + n] = 0x654321
                if pair >= 4 { expected[DSP56K.a2 + n] = 255 }
            case 2, 3:
                let base = pair == 2 ? DSP56K.x0 : DSP56K.y0
                expected[base + 1] = 0xABCDEF
                expected[base] = 0x654321
            default:
                let n = pair & 1
                expected[DSP56K.a1 + n] = 0xABCDEF
                expected[DSP56K.a1 + (1 - n)] = 0x654321
                expected[DSP56K.a2 + n] = 255
                expected[DSP56K.a2 + (1 - n)] = 0
                expected[DSP56K.a0] = 0
                expected[DSP56K.b0] = 0
            }
            dsp.executeInstruction()
            XCTAssertNil(dsp.executionFault)
            XCTAssertEqual(dsp.registerBank, expected)
            XCTAssertEqual(dsp.instructionCycles, 2)
        }
    }

    func testEveryPairStoresOriginalRegisters() {
        let values: [UInt32] = [0x111111, 0x222222, 0x333333, 0x444444, 0x555555, 0x666666]
        let expected: [(UInt32, UInt32)] = [
            (0x555555, 0x111111), (0x666666, 0x222222),
            (0x444444, 0x333333), (0x222222, 0x111111),
            (0x555555, 0x111111), (0x666666, 0x222222),
            (0x555555, 0x666666), (0x666666, 0x555555)
        ]
        for pair in 0..<8 {
            var dsp = machine(pair, loading: false)
            for (r, value) in zip([DSP56K.a0, DSP56K.b0, DSP56K.x0, DSP56K.x1, DSP56K.a1, DSP56K.b1], values) { dsp.writeRegister(r, value) }
            dsp.writeRegister(DSP56K.y0, 0x111111)
            dsp.writeRegister(DSP56K.y1, 0x222222)
            dsp.executeInstruction()
            XCTAssertNil(dsp.executionFault)
            XCTAssertEqual(dsp.readWord(DSP56K.xMemory, 7), expected[pair].0)
            XCTAssertEqual(dsp.readWord(DSP56K.yMemory, 7), expected[pair].1)
        }
    }

    func testAccumulatorStoresScaleAndSaturateButA10DoesNot() {
        for (pair, extensionWord, high, low, scale, expectedX, expectedY, limited): (Int, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, Bool) in [
            (4, 1, 0x234567, 0x89ABCD, 0, 0x7FFFFF, 0xFFFFFF, true),
            (5, 0xFE, 0xFFFFFF, 0x123456, 0, 0x800000, 0, true),
            (4, 0, 0x400000, 3, 1, 0x200000, 1, false),
            (5, 0, 0x200000, 1, 2, 0x400000, 2, false),
            (0, 1, 0x234567, 0x89ABCD, 0, 0x234567, 0x89ABCD, false)
        ] {
            var dsp = machine(pair, loading: false)
            let n = pair & 1
            dsp.writeRegister(DSP56K.a2 + n, extensionWord)
            dsp.writeRegister(DSP56K.a1 + n, high)
            dsp.writeRegister(DSP56K.a0 + n, low)
            dsp.writeRegister(DSP56K.sr, 0x300 | scale << 10)
            dsp.executeInstruction()
            XCTAssertNil(dsp.executionFault)
            XCTAssertEqual(dsp.readWord(DSP56K.xMemory, 7), expectedX)
            XCTAssertEqual(dsp.readWord(DSP56K.yMemory, 7), expectedY)
            XCTAssertEqual(dsp.registerBank[DSP56K.sr] & DSP56K.limitFlag != 0, limited)
        }
    }

    func testOneAddressUpdateAndOldALUValue() {
        var dsp = machine(4, loading: false, field: 24, effective: true, operation: 0x40)
        dsp.writeRegister(DSP56K.r0, 7)
        dsp.writeRegister(DSP56K.a, 0x200000)
        dsp.writeRegister(DSP56K.a0, 0x123456)
        dsp.writeRegister(DSP56K.x0, 0x100000)
        dsp.executeInstruction()
        XCTAssertNil(dsp.executionFault)
        XCTAssertEqual(dsp.readWord(DSP56K.xMemory, 7), 0x200000)
        XCTAssertEqual(dsp.readWord(DSP56K.yMemory, 7), 0x123456)
        XCTAssertEqual(dsp.registerBank[DSP56K.r0], 8)
        XCTAssertEqual(dsp.registerBank[DSP56K.a1], 0x300000)
    }

    func testReservedImmediateAndDuplicateDestinationDoNotConsumeHostData() {
        for (pair, field, operation): (Int, UInt32, UInt32) in [(2, 52, 0), (4, 24, 0x40), (6, 24, 0x48)] {
            var dsp = machine(pair, loading: true, field: field, effective: true, operation: operation)
            dsp.writeRegister(DSP56K.r0, 0xFFEB)
            for r in 5...7 { dsp.writeHI(0x12, register: r) }
            let before = dsp.registerBank
            dsp.executeInstruction()
            XCTAssertNotNil(dsp.executionFault)
            XCTAssertEqual(dsp.registerBank, before)
            XCTAssertEqual(dsp.readWord(DSP56K.xMemory, 0xFFE9) & 1, 1)
        }
    }
}
