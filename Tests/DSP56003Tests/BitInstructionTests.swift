import XCTest
import DSP56003

final class BitInstructionTests: XCTestCase {
    private func machine(_ words: [UInt32]) -> DSP56K {
        var dsp = DSP56K()
        for (address, word) in words.enumerated() { dsp.writeWord(DSP56K.pMemory, UInt32(address), word) }
        dsp.launch(chipMode: 0)
        return dsp
    }

    // DSP56000UM A-40–A-69: BCLR, BSET, BCHG, BTST, respectively.
    private let operations: [UInt32] = [0x0A0000, 0x0A0020, 0x0B0000, 0x0B0020]

    private func result(_ operation: Int, _ value: UInt32, _ mask: UInt32) -> UInt32 {
        switch operation {
        case 0: return value & ~mask
        case 1: return value | mask
        case 2: return value ^ mask
        default: return value
        }
    }

    func testEveryBitAndOperationOnDataRegisters() {
        for r in 4...7 {
            for (operation, base) in operations.enumerated() {
                for bit in 0..<24 {
                    for value: UInt32 in [0x555555, 0xAAAAAA] {
                        let mask = UInt32(1) << bit
                        var dsp = machine([base | 0xC040 | UInt32(r << 8) | UInt32(bit)])
                        dsp.writeRegister(r, value)
                        dsp.writeRegister(DSP56K.sr, 0x3FE | (value & mask == 0 ? 1 : 0))
                        dsp.executeInstruction()
                        XCTAssertNil(dsp.executionFault)
                        XCTAssertEqual(dsp.registerBank[r], result(operation, value, mask))
                        XCTAssertEqual(dsp.registerBank[DSP56K.sr], 0x3FE | (value & mask == 0 ? 0 : 1))
                        XCTAssertEqual(dsp.programCounter, 1)
                        XCTAssertEqual(dsp.instructionCycles, 4)
                    }
                }
            }
        }
    }

    func testShortAndPeripheralMemoryForms() {
        for space in 0...1 {
            for (operation, base) in operations.enumerated() {
                for form: UInt32 in [0, 0x8000] {
                    for bit: UInt32 in [0, 14, 23] {
                        let address: UInt32 = form == 0 ? 0x24 : 0xFFE4
                        let value: UInt32 = 0xABCDEF, mask = UInt32(1) << bit
                        var dsp = machine([base | form | 0x2400 | UInt32(space << 6) | bit])
                        dsp.memoryEnabled = true
                        dsp.writeWord(space, address, value)
                        dsp.executeInstruction()
                        XCTAssertNil(dsp.executionFault)
                        XCTAssertEqual(dsp.readWord(space, address), result(operation, value, mask))
                        XCTAssertEqual(dsp.readWord(1 - space, address), 0)
                        XCTAssertEqual(dsp.registerBank[DSP56K.sr], 0x300 | (value & mask == 0 ? 0 : 1))
                        XCTAssertEqual(dsp.instructionCycles, 4)
                    }
                }
            }
        }
    }

    func testManualPeripheralExamples() {
        // A-40: BCHG #7,X:<<$FFE2; A-48: BCLR #14,X:<<$FFE4;
        // A-64 explanation: BTST #1,X:<<$FFEE.
        var dsp = machine([0x0BA207, 0x0AA40E, 0x0BAE21])
        dsp.writeWord(DSP56K.xMemory, 0xFFE2, 0)
        dsp.writeWord(DSP56K.xMemory, 0xFFE4, 0xFFFFFF)
        dsp.writeWord(DSP56K.xMemory, 0xFFEE, 2)
        dsp.executeInstruction()
        XCTAssertEqual(dsp.readWord(DSP56K.xMemory, 0xFFE2), 0x80)
        XCTAssertEqual(dsp.registerBank[DSP56K.sr], 0x300)
        dsp.executeInstruction()
        XCTAssertEqual(dsp.readWord(DSP56K.xMemory, 0xFFE4), 0xFFBFFF)
        XCTAssertEqual(dsp.registerBank[DSP56K.sr], 0x301)
        dsp.executeInstruction()
        XCTAssertEqual(dsp.readWord(DSP56K.xMemory, 0xFFEE), 2)
        XCTAssertEqual(dsp.registerBank[DSP56K.sr], 0x301)
        XCTAssertNil(dsp.executionFault)
    }

    func testEffectiveAddressForms() {
        for space in 0...1 {
            for (operation, base) in operations.enumerated() {
                for mode in [0, 1, 2, 3, 4, 5, 7] {
                    for n in 0..<8 {
                        let address: UInt32 = mode == 5 ? 35 : (mode == 7 ? 31 : 32)
                        let updated: UInt32 = [29, 35, 31, 33, 32, 32, 32, 31][mode]
                        let word = base | 0x4000 | UInt32((mode * 8 + n) << 8) | UInt32(space << 6) | 7
                        var dsp = machine([word])
                        dsp.writeRegister(DSP56K.r0 + n, 32)
                        dsp.writeRegister(DSP56K.n0 + n, 3)
                        dsp.writeWord(space, address, 0x80)
                        dsp.executeInstruction()
                        XCTAssertNil(dsp.executionFault)
                        XCTAssertEqual(dsp.readWord(space, address), result(operation, 0x80, 0x80))
                        XCTAssertEqual(dsp.registerBank[DSP56K.r0 + n], updated)
                        XCTAssertEqual(dsp.registerBank[DSP56K.sr], 0x301)
                        XCTAssertEqual(dsp.instructionCycles, mode >= 5 ? 6 : 4)
                    }
                }
                var absolute = machine([base | 0x7000 | UInt32(space << 6) | 7, 0x80])
                absolute.writeWord(space, 0x80, 0x80)
                absolute.executeInstruction()
                XCTAssertNil(absolute.executionFault)
                XCTAssertEqual(absolute.readWord(space, 0x80), result(operation, 0x80, 0x80))
                XCTAssertEqual(absolute.programCounter, 2)
                XCTAssertEqual(absolute.instructionCycles, 6)
            }
        }
    }

    func testStatusRegisterCarryException() {
        for (operation, base) in operations.enumerated() {
            for bit: UInt32 in [0, 1, 6, 7, 8, 10, 11, 13, 14] {
                for value: UInt32 in [0x300, 0x6FFF] {
                    var dsp = machine([base | 0xF940 | bit])
                    dsp.writeRegister(DSP56K.sr, value)
                    dsp.executeInstruction()
                    let mask = UInt32(1) << bit
                    let expected = operation == 3 ? (value & ~1) | (value & mask == 0 ? 0 : 1) : result(operation, value, mask)
                    XCTAssertNil(dsp.executionFault)
                    XCTAssertEqual(dsp.registerBank[DSP56K.sr], expected)
                }
            }
        }
    }

    func testAccumulatorScalingLimitingAndSignBeforeModification() {
        // Input A2:A1:A0, scale bits, and the independently specified shifter output.
        let cases: [(UInt32, UInt32, UInt32, UInt32, UInt32, Bool)] = [
            (0, 0x400002, 0x123456, 0, 0x400002, false),
            (0, 0x400002, 0x123456, 0x400, 0x200001, false),
            (0, 0x200001, 0x800000, 0x800, 0x400003, false),
            (0, 0x800000, 0, 0, 0x7FFFFF, true),
            (0xFF, 0x700000, 0, 0, 0x800000, true),
            (0, 0x400000, 0, 0x800, 0x7FFFFF, true),
            (0xFF, 0x800001, 0, 0x400, 0xC00000, false)
        ]
        for n in 0...1 {
            for (operation, base) in operations.enumerated() {
                for (high, middle, low, scale, shifted, limited) in cases {
                    var dsp = machine([base | 0xC040 | UInt32((DSP56K.a + n) << 8) | 23])
                    dsp.writeRegister(DSP56K.a2 + n, high)
                    dsp.writeRegister(DSP56K.a1 + n, middle)
                    dsp.writeRegister(DSP56K.a0 + n, low)
                    dsp.writeRegister(DSP56K.sr, 0x33E | scale)
                    dsp.executeInstruction()
                    XCTAssertNil(dsp.executionFault)
                    XCTAssertEqual(dsp.registerBank[DSP56K.a1 + n], operation == 3 ? middle : result(operation, shifted, 0x800000))
                    XCTAssertEqual(dsp.registerBank[DSP56K.a0 + n], operation == 3 ? low : 0)
                    XCTAssertEqual(dsp.registerBank[DSP56K.a2 + n], operation == 3 ? high : (shifted & 0x800000 == 0 ? 0 : 255))
                    XCTAssertEqual(dsp.registerBank[DSP56K.sr] & ~UInt32(0x80), 0x33E | scale | (limited ? 0x40 : 0) | (shifted & 0x800000 == 0 ? 0 : 1))
                }
            }
        }
    }

    func testScalingFlagUsesBothOriginalAccumulatorsAndIsSticky() {
        for (scale, middle): (UInt32, UInt32) in [(0, 0x400000), (0x400, 0x800000), (0x800, 0x200000)] {
            for n in 0...1 {
                // BTST on one accumulator must also inspect the other accumulator for S.
                var dsp = machine([0x0BCE60 | UInt32(n << 8), 0x0BCE60 | UInt32(n << 8)])
                dsp.writeRegister(DSP56K.a1 + 1 - n, middle)
                dsp.writeRegister(DSP56K.sr, 0x300 | scale)
                dsp.executeInstruction()
                XCTAssertEqual(dsp.registerBank[DSP56K.sr], 0x380 | scale)
                dsp.writeRegister(DSP56K.a1 + 1 - n, 0)
                dsp.executeInstruction()
                XCTAssertEqual(dsp.registerBank[DSP56K.sr], 0x380 | scale)
                XCTAssertNil(dsp.executionFault)
            }
        }
    }

    func testSSHModificationDoesNotPopButTestDoes() {
        var dsp = machine([0x0AFC60, 0x0BFC60]) // BSET #0,SSH; BTST #0,SSH
        dsp.writeRegister(DSP56K.ssh, 0x1200)
        dsp.writeRegister(DSP56K.ssl, 0x3456)
        dsp.executeInstruction()
        XCTAssertEqual(dsp.registerBank[DSP56K.sp], 1)
        XCTAssertEqual(dsp.registerBank[DSP56K.ssh], 0x1201)
        XCTAssertEqual(dsp.registerBank[DSP56K.ssl], 0x3456)
        XCTAssertEqual(dsp.registerBank[DSP56K.sr], 0x300)
        dsp.executeInstruction()
        XCTAssertEqual(dsp.registerBank[DSP56K.sp], 0)
        XCTAssertEqual(dsp.registerBank[DSP56K.sr], 0x301)
        XCTAssertNil(dsp.executionFault)
    }

    func testBTSTHostDataConsumesWithoutPublishing() {
        var dsp = machine([0x0BAB20]) // BTST #0,X:<<$FFEB
        for byte: Int in 5...7 { dsp.writeHI(byte == 7 ? 1 : 0, register: byte) }
        XCTAssertEqual(dsp.readWord(DSP56K.xMemory, 0xFFE9) & 1, 1)
        dsp.executeInstruction()
        XCTAssertNil(dsp.executionFault)
        XCTAssertEqual(dsp.registerBank[DSP56K.sr], 0x301)
        XCTAssertEqual(dsp.readWord(DSP56K.xMemory, 0xFFE9) & 1, 0)
        XCTAssertEqual(dsp.readHI(2) & 1, 0)
    }

// DSP56000UM A-115/A-129/A-135/A-143: these are register bit jumps,
    // not reserved bit-modification encodings.
    func testRegisterBitJumpsAndCalls() {
        for base: UInt32 in [0x0AC400, 0x0AC420, 0x0BC400, 0x0BC420] {
            for value: UInt32 in [0, 1] {
                var dsp = machine([base, 4, 0, 0, 0x0C])
                dsp.writeRegister(DSP56K.x0, value)
                dsp.writeRegister(DSP56K.sr, 0x301)
                let taken = (value != 0) == (base & 0x20 != 0)
                let call = base & 0x10000 != 0
                dsp.executeInstruction()
                XCTAssertNil(dsp.executionFault)
                XCTAssertEqual(dsp.programCounter, taken ? 4 : 2)
                XCTAssertEqual(dsp.instructionCycles, 6)
                XCTAssertEqual(dsp.registerBank[DSP56K.sr], 0x301)
                XCTAssertEqual(dsp.registerBank[DSP56K.x0], value)
                XCTAssertEqual(dsp.registerBank[DSP56K.sp], taken && call ? 1 : 0)
                if taken && call {
                    XCTAssertEqual(dsp.registerBank[DSP56K.ssh], 2)
                    dsp.executeInstruction()
                    XCTAssertEqual(dsp.programCounter, 2)
                    XCTAssertEqual(dsp.registerBank[DSP56K.sp], 0)
                }
            }
        }
    }

    

    func testRejectedBitInstructionsHaveNoOperandSideEffects() {
        var rejected: [UInt32] = []
        for base in operations {
            for bit: UInt32 in 24...31 {
                rejected += [base | 0x5800 | bit, base | 0xAB00 | bit, base | 0xFC40 | bit]
            }
            for field: UInt32 in 49...55 { rejected.append(base | 0x4000 | (field << 8)) }
            for r: UInt32 in Array(0...3) + Array(40...56) { rejected.append(base | 0xC040 | (r << 8)) }
            rejected += [base | 0xCE40, base | 0xCF40]
        }
        for word in rejected {
            var dsp = machine([word, 0xFFEB])
            dsp.writeRegister(DSP56K.r0, 0xFFEB)
            dsp.writeRegister(DSP56K.ssh, 0x1234)
            dsp.writeRegister(DSP56K.sr, 0xF7F)
            for byte: Int in 5...7 { dsp.writeHI(UInt8(byte), register: byte) }
            let before = dsp.registerBank
            dsp.executeInstruction()
            XCTAssertNotNil(dsp.executionFault, String(word, radix: 16))
            XCTAssertEqual(dsp.faultInstruction, word)
            XCTAssertEqual(dsp.faultAddress, 0)
            XCTAssertEqual(dsp.programCounter, 0)
            XCTAssertEqual(dsp.registerBank, before)
            XCTAssertEqual(dsp.readWord(DSP56K.xMemory, 0xFFE9) & 1, 1)
            XCTAssertEqual(dsp.readHI(2) & 1, 0)
            XCTAssertEqual(dsp.readWord(DSP56K.xMemory, 0xFFEB), 0x050607)
        }
    }
}
