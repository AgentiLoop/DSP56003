import XCTest
import DSP56003

final class PairedMoveTests: XCTestCase {
    private func machine(_ word: UInt32) -> DSP56K {
        var dsp = DSP56K()
        dsp.writeWord(DSP56K.pMemory, 0, word)
        dsp.launch(chipMode: 0)
        return dsp
    }

    func testClassIAllRegistersAndDirections() {
        for space in 0...1 {
            for selector in 0..<16 {
                for loading in [false, true] {
                    let word = UInt32(0x100000 | selector << 16 | space << 14 | 24 << 8) | (loading ? 0x8000 : 0)
                    var dsp = machine(word)
                    let memoryRegister = [space == 0 ? DSP56K.x0 : DSP56K.y0, space == 0 ? DSP56K.x1 : DSP56K.y1, DSP56K.a, DSP56K.b][space == 0 ? selector >> 2 : selector & 3]
                    let accumulator = space == 0 ? (selector >> 1) & 1 : selector >> 3
                    let target = (space == 0 ? DSP56K.y0 : DSP56K.x0) + (space == 0 ? selector & 1 : (selector >> 2) & 1)
                    dsp.writeRegister(DSP56K.a, 0x123456)
                    dsp.writeRegister(DSP56K.b, 0xFEDCBA)
                    for r in 4...7 { dsp.writeRegister(r, UInt32(r * 17)) }
                    dsp.writeRegister(DSP56K.r0, 7)
                    dsp.writeWord(space, 7, 0xABCDEF)
                    let oldMemorySource = memoryRegister == DSP56K.a ? 0x123456 : (memoryRegister == DSP56K.b ? 0xFEDCBA : UInt32(memoryRegister * 17))
                    dsp.executeInstruction()
                    XCTAssertNil(dsp.executionFault)
                    XCTAssertEqual(dsp.registerBank[target], accumulator == 0 ? 0x123456 : 0xFEDCBA)
                    XCTAssertEqual(dsp.registerBank[DSP56K.r0], 8)
                    if loading {
                        let r = memoryRegister >= DSP56K.a ? DSP56K.a1 + memoryRegister - DSP56K.a : memoryRegister
                        XCTAssertEqual(dsp.registerBank[r], 0xABCDEF)
                        if memoryRegister >= DSP56K.a {
                            XCTAssertEqual(dsp.registerBank[DSP56K.a2 + memoryRegister - DSP56K.a], 255)
                            XCTAssertEqual(dsp.registerBank[DSP56K.a0 + memoryRegister - DSP56K.a], 0)
                        }
                    } else { XCTAssertEqual(dsp.readWord(space, 7), oldMemorySource) }
                }
            }
        }
    }

    func testClassIIStoresOldAccumulatorAndLoadsOldInputAlongsideALU() {
        for space in 0...1 {
            for n in 0...1 {
                var dsp = machine(UInt32(0x080000 | n << 16 | space << 15 | 24 << 8 | 0x13 | (1 - n) << 3))
                dsp.writeRegister(DSP56K.a + n, 0x800000)
                dsp.writeRegister(DSP56K.r0, 7)
                dsp.writeRegister(space == 0 ? DSP56K.x0 : DSP56K.y0, 0xABCDEF)
                dsp.executeInstruction()
                XCTAssertNil(dsp.executionFault)
                XCTAssertEqual(dsp.readWord(space, 7), 0x800000)
                XCTAssertEqual(dsp.registerBank[DSP56K.a1 + n], 0xABCDEF)
                XCTAssertEqual(dsp.registerBank[DSP56K.a2 + n], 255)
                XCTAssertEqual(dsp.registerBank[DSP56K.a0 + n], 0)
                XCTAssertEqual(dsp.registerBank[DSP56K.a1 + 1 - n], 0)
                XCTAssertEqual(dsp.registerBank[DSP56K.r0], 8)
            }
        }
    }

    func testImmediateAbsoluteAndOldALUSources() {
        for space in 0...1 {
            for field: UInt32 in [48, 52] {
                var dsp = machine(0x108040 | UInt32(space << 14) | field << 8)
                dsp.writeWord(DSP56K.pMemory, 1, 7)
                dsp.writeWord(space, 7, 0x654321)
                dsp.writeRegister(DSP56K.a, 0x200000)
                dsp.writeRegister(DSP56K.x0, 0x100000)
                dsp.executeInstruction()
                XCTAssertNil(dsp.executionFault)
                XCTAssertEqual(dsp.registerBank[DSP56K.a1], 0x300000)
                XCTAssertEqual(dsp.registerBank[space == 0 ? DSP56K.y0 : DSP56K.x0], 0x200000)
                XCTAssertEqual(dsp.registerBank[space == 0 ? DSP56K.x0 : DSP56K.y0], field == 52 ? 7 : 0x654321)
                XCTAssertEqual(dsp.programCounter, 2)
                XCTAssertEqual(dsp.instructionCycles, 4)
            }
        }
    }

    func testLimitingScalingAndStickySUseOldAccumulators() {
        for (scale, expected): (UInt32, UInt32) in [(0, 0x600000), (1, 0x300000), (2, 0x7FFFFF)] {
            var dsp = machine(0x182013) // clr a  a,x:(r0) a,y0
            dsp.writeRegister(DSP56K.a, 0x600000)
            dsp.writeRegister(DSP56K.sr, 0x300 | scale << 10)
            dsp.executeInstruction()
            XCTAssertNil(dsp.executionFault)
            XCTAssertEqual(dsp.readWord(DSP56K.xMemory, 0), expected)
            XCTAssertEqual(dsp.registerBank[DSP56K.y0], expected)
            XCTAssertEqual(dsp.registerBank[DSP56K.a1], 0)
            XCTAssertEqual(dsp.registerBank[DSP56K.sr] & 0x40, scale == 2 ? 0x40 : 0)
            XCTAssertEqual(dsp.registerBank[DSP56K.sr] & 0x80, scale == 0 ? 0 : 0x80)
        }
    }

    func testIllegalFormsHaveNoHostReadOrAddressSideEffects() {
        for word: UInt32 in [0x189840, 0x081813, 0x083000, 0x103400, 0x10B100] {
            var dsp = machine(word)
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
