import XCTest
import DSP56003

final class DivideNormalizeTests: XCTestCase {
    private func setAccumulator(_ dsp: inout DSP56K, _ n: Int, _ bits: UInt64) {
        dsp.writeRegister(DSP56K.a0 + n, UInt32(truncatingIfNeeded: bits))
        dsp.writeRegister(DSP56K.a1 + n, UInt32(truncatingIfNeeded: bits >> 24))
        dsp.writeRegister(DSP56K.a2 + n, UInt32(bits >> 48))
    }

    private func accumulator(_ dsp: DSP56K, _ n: Int) -> UInt64 {
        UInt64(dsp.registerBank[DSP56K.a2 + n]) << 48
            | UInt64(dsp.registerBank[DSP56K.a1 + n]) << 24
            | UInt64(dsp.registerBank[DSP56K.a0 + n])
    }

    func testDIVAllOperandsSignsCarryAndOverflow() {
        // DSP56000UM A-82–87: one iteration, only C/V and sticky L change.
        let cases: [(UInt64, UInt32, UInt32, UInt64, UInt32)] = [
            (0x00100000000000, 0x400000, 0xBC, 0xFFE00000000000, 0xBC),
            (0x00100000000000, 0xC00000, 0xBD, 0xFFE00000000001, 0xBC),
            (0xFFF00000000000, 0x400000, 0xBC, 0x00200000000000, 0xBD),
            (0xFFF00000000000, 0xC00000, 0xBD, 0x00200000000001, 0xBD),
            (0x40000000000000, 0, 0xBC, 0x80000000000000, 0xFE),
            (0x80000000000000, 0, 0xBD, 1, 0xFF),
            (0, 0, 0xFE, 0, 0xFD)
        ]
        for n in 0...1 {
            for (selector, source) in [DSP56K.x0, DSP56K.y0, DSP56K.x1, DSP56K.y1].enumerated() {
                for (input, divisor, flags, expected, expectedFlags) in cases {
                    var dsp = DSP56K()
                    dsp.writeWord(DSP56K.pMemory, 0, 0x018040 | UInt32(selector << 4 | n << 3))
                    dsp.launch(chipMode: 0)
                    setAccumulator(&dsp, n, input)
                    setAccumulator(&dsp, 1 - n, 0x123456789ABCDE)
                    dsp.writeRegister(source, divisor)
                    dsp.writeRegister(DSP56K.sr, 0x300 | flags)
                    let before = dsp.registerBank
                    dsp.executeInstruction()
                    XCTAssertNil(dsp.executionFault)
                    XCTAssertEqual(accumulator(dsp, n), expected)
                    XCTAssertEqual(dsp.registerBank[DSP56K.sr], 0x300 | expectedFlags)
                    for r in 0..<64 where ![DSP56K.a0 + n, DSP56K.a1 + n, DSP56K.a2 + n, DSP56K.sr].contains(r) {
                        XCTAssertEqual(dsp.registerBank[r], before[r])
                    }
                    XCTAssertEqual(dsp.programCounter, 1)
                    XCTAssertEqual(dsp.instructionCycles, 2)
                }
            }
        }
    }

    func testDIVManualRepeatedQuotientAndRemainder() {
        // A-84: 24 iterations leave A=$FF:EDCCAA:654321.
        var dsp = DSP56K()
        dsp.writeWord(DSP56K.pMemory, 0, 0x0618A0)
        dsp.writeWord(DSP56K.pMemory, 1, 0x018040)
        dsp.launch(chipMode: 0)
        setAccumulator(&dsp, 0, 0x000E66D7F2832C)
        dsp.writeRegister(DSP56K.x0, 0x123456)
        for _ in 0..<25 { dsp.executeInstruction() }
        XCTAssertNil(dsp.executionFault)
        XCTAssertEqual(accumulator(dsp, 0), 0xFFEDCCAA654321)
        XCTAssertEqual(dsp.programCounter, 2)
    }

    func testNORMAllRegistersBranchesWrappingAndFlags() {
        // A-240–241: use incoming E/U/Z, preserve C, and wrap Rn at 16 bits.
        let cases: [(UInt64, UInt32, UInt32, UInt64, UInt32, UInt32)] = [
            (1, 0x11, 0, 2, 0x11, 0xFFFF),
            (0xFFFFFFFFFFFFFF, 0x19, 0, 0xFFFFFFFFFFFFFE, 0x19, 0xFFFF),
            (0x0000800000000000, 0x21, 0xFFFF, 0x00400000000000, 1, 0),
            (0xFF000000000000, 0x29, 0xFFFF, 0xFF800000000000, 9, 0),
            (0x00400000000000, 1, 7, 0x00400000000000, 1, 7),
            (0, 0x15, 7, 0, 0x15, 7),
            (1, 1, 7, 1, 1, 7),
            (0x40000000000000, 0x11, 7, 0x80000000000000, 0x7B, 6),
            (1, 0x53, 7, 2, 0x51, 6)
        ]
        for n in 0...1 {
            for r in 0..<8 {
                for (input, flags, address, expected, expectedFlags, expectedAddress) in cases {
                    var dsp = DSP56K()
                    dsp.writeWord(DSP56K.pMemory, 0, 0x01D815 | UInt32(r << 8 | n << 3))
                    dsp.launch(chipMode: 0)
                    setAccumulator(&dsp, n, input)
                    dsp.writeRegister(DSP56K.r0 + r, address)
                    dsp.writeRegister(DSP56K.m0 + r, 3)
                    dsp.writeRegister(DSP56K.sr, 0x300 | flags)
                    let before = dsp.registerBank
                    dsp.executeInstruction()
                    XCTAssertNil(dsp.executionFault)
                    XCTAssertEqual(accumulator(dsp, n), expected)
                    XCTAssertEqual(dsp.registerBank[DSP56K.sr], 0x300 | expectedFlags)
                    XCTAssertEqual(dsp.registerBank[DSP56K.r0 + r], expectedAddress)
                    for code in 0..<64 where ![DSP56K.a0 + n, DSP56K.a1 + n, DSP56K.a2 + n, DSP56K.r0 + r, DSP56K.sr].contains(code) {
                        XCTAssertEqual(dsp.registerBank[code], before[code])
                    }
                    XCTAssertEqual(dsp.programCounter, 1)
                    XCTAssertEqual(dsp.instructionCycles, 2)
                }
            }
        }
    }

    func testNORMManualRepeatedNormalization() {
        // A-240: 47 iterations, of which 46 shift and one is a NOP.
        var dsp = DSP56K()
        dsp.writeWord(DSP56K.pMemory, 0, 0x062FA0)
        dsp.writeWord(DSP56K.pMemory, 1, 0x01DB15)
        dsp.launch(chipMode: 0)
        setAccumulator(&dsp, 0, 1)
        dsp.writeRegister(DSP56K.sr, 0x310)
        for _ in 0..<48 { dsp.executeInstruction() }
        XCTAssertNil(dsp.executionFault)
        XCTAssertEqual(accumulator(dsp, 0), 0x00400000000000)
        XCTAssertEqual(dsp.registerBank[DSP56K.r0 + 3], 0xFFD2)
        XCTAssertEqual(dsp.programCounter, 2)
    }
}
