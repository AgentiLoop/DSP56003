import XCTest
import DSP56003

final class ImmediateMultiplyTests: XCTestCase {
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

    func testEveryFormSourceExponentSignAndAccumulator() {
        for q in 0..<4 {
            for exponent in 1...23 {
                for form in 0..<4 {
                    for sign in 0..<2 {
                        for n in 0..<2 {
                            for source: Int64 in [0, 1, -1, 0x654321, -0x800000, 0x7FFFFF] {
                                let word: UInt32 = 0x0100C0 | UInt32(exponent << 8 | q << 4 | n << 3 | sign << 2 | form)
                                var dsp = machine([word])
                                let r = [DSP56K.y1, DSP56K.x0, DSP56K.y0, DSP56K.x1][q]
                                dsp.writeRegister(r, UInt32(truncatingIfNeeded: source))
                                dsp.writeRegister(DSP56K.a0 + n, 0x800001)
                                dsp.writeRegister(DSP56K.a1 + n, 3)
                                dsp.writeRegister(DSP56K.sr, 0x3C1)
                                var value = source * (Int64(1) << (24 - exponent)) * (sign == 0 ? 1 : -1)
                                if form & 2 != 0 { value += 0x3800001 }
                                if form & 1 != 0 {
                                    // Independent quotient/remainder nearest-even oracle.
                                    let unit: Int64 = 1 << 24
                                    var quotient = value / unit
                                    let remainder = value % unit
                                    if abs(remainder) > unit / 2 || (abs(remainder) == unit / 2 && quotient & 1 != 0) {
                                        quotient += value < 0 ? -1 : 1
                                    }
                                    value = quotient * unit
                                }
                                dsp.executeInstruction()
                                XCTAssertNil(dsp.executionFault)
                                XCTAssertEqual(bits(dsp, n), UInt64(bitPattern: value) & 0xFFFFFFFFFFFFFF)
                                XCTAssertEqual(bits(dsp, 1 - n), 0)
                                XCTAssertEqual(dsp.registerBank[r], UInt32(truncatingIfNeeded: source) & 0xFFFFFF)
                                var flags: UInt32 = 0x3C1
                                if value == 0 { flags |= 4 }
                                if value < 0 { flags |= 8 }
                                if (value >> 47) != 0 && (value >> 47) != -1 { flags |= 32 }
                                if ((value >> 47) & 1) == ((value >> 46) & 1) { flags |= 16 }
                                XCTAssertEqual(dsp.registerBank[DSP56K.sr], flags)
                                XCTAssertEqual(dsp.programCounter, 1)
                                XCTAssertEqual(dsp.instructionCycles, 2)
                            }
                        }
                    }
                }
            }
        }
    }

    func testScaledRoundingTiesAndOverflow() {
        for scale: UInt32 in [0, 0x400, 0x800] {
            let unit: Int64 = scale == 0x400 ? 1 << 25 : (scale == 0x800 ? 1 << 23 : 1 << 24)
            for form: UInt32 in [1, 3] {
                for source: Int64 in [-7, -5, -3, -1, 1, 3, 5, 7] {
                    var dsp = machine([0x0101D0 | form]) // X0 * 2^-1
                    dsp.writeRegister(DSP56K.x0, UInt32(truncatingIfNeeded: source))
                    dsp.writeRegister(DSP56K.sr, 0x301 | scale)
                    let value = source * (1 << 23)
                    var q = value / unit
                    let r = value % unit
                    if abs(r) > unit / 2 || (abs(r) == unit / 2 && q & 1 != 0) { q += value < 0 ? -1 : 1 }
                    dsp.executeInstruction()
                    XCTAssertNil(dsp.executionFault)
                    XCTAssertEqual(bits(dsp, 0), UInt64(bitPattern: q * unit) & 0xFFFFFFFFFFFFFF)
                    XCTAssertEqual(dsp.registerBank[DSP56K.sr] & 0xF01, 0x301 | scale)
                }
            }
        }
        var dsp = machine([0x0101D2])
        dsp.writeRegister(DSP56K.x0, 1)
        dsp.writeRegister(DSP56K.a2, 0x7F)
        dsp.writeRegister(DSP56K.a1, 0xFFFFFF)
        dsp.writeRegister(DSP56K.a0, 0xFFFFFF)
        dsp.executeInstruction()
        XCTAssertEqual(bits(dsp, 0), 0x800000007FFFFF)
        XCTAssertEqual(dsp.registerBank[DSP56K.sr] & 0x4A, 0x4A)
    }

    func testReservedExponentsAndScalingHaveNoSideEffects() {
        for exponent in [0, 24, 25, 26, 27, 28, 29, 30, 31] {
            for form: UInt32 in 0..<4 {
                var dsp = machine([0x0100C0 | UInt32(exponent << 8) | form])
                let before = dsp.registerBank
                dsp.executeInstruction()
                XCTAssertNotNil(dsp.executionFault)
                XCTAssertEqual(dsp.registerBank, before)
                XCTAssertEqual(dsp.programCounter, 0)
            }
        }
        var dsp = machine([0x0101D3])
        dsp.writeRegister(DSP56K.sr, 0xF00)
        let before = dsp.registerBank
        dsp.executeInstruction()
        XCTAssertNotNil(dsp.executionFault)
        XCTAssertEqual(dsp.registerBank, before)
    }

    func testRepeatAndSplitClockBudgets() {
        var whole = machine([0x0603A0, 0x0101D2, 0x86])
        whole.writeRegister(DSP56K.x0, 2)
        var split = whole
        whole.tick(clocks: 10)
        for _ in 0..<10 { split.tick(clocks: 1) }
        XCTAssertNil(whole.executionFault)
        XCTAssertEqual(bits(whole, 0), 0x3000000)
        XCTAssertEqual(whole.registerBank, split.registerBank)
        XCTAssertEqual(whole.programCounter, 2)
        XCTAssertEqual(split.programCounter, 2)
    }
}
