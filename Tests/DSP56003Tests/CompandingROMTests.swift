import XCTest
import DSP56003

final class CompandingROMTests: XCTestCase {
    // Motorola DSP56001/D Appendix C, PDF pages 53–54, M_00–M_7F and A_80–A_FF.
    // Expected values from the vendor ROM listing.
    private let expected: [UInt32] = """
    7D7C00 797C00 757C00 717C00 6D7C00 697C00 657C00 617C00
    5D7C00 597C00 557C00 517C00 4D7C00 497C00 457C00 417C00
    3E7C00 3C7C00 3A7C00 387C00 367C00 347C00 327C00 307C00
    2E7C00 2C7C00 2A7C00 287C00 267C00 247C00 227C00 207C00
    1EFC00 1DFC00 1CFC00 1BFC00 1AFC00 19FC00 18FC00 17FC00
    16FC00 15FC00 14FC00 13FC00 12FC00 11FC00 10FC00 0FFC00
    0F3C00 0EBC00 0E3C00 0DBC00 0D3C00 0CBC00 0C3C00 0BBC00
    0B3C00 0ABC00 0A3C00 09BC00 093C00 08BC00 083C00 07BC00
    075C00 071C00 06DC00 069C00 065C00 061C00 05DC00 059C00
    055C00 051C00 04DC00 049C00 045C00 041C00 03DC00 039C00
    036C00 034C00 032C00 030C00 02EC00 02CC00 02AC00 028C00
    026C00 024C00 022C00 020C00 01EC00 01CC00 01AC00 018C00
    017400 016400 015400 014400 013400 012400 011400 010400
    00F400 00E400 00D400 00C400 00B400 00A400 009400 008400
    007800 007000 006800 006000 005800 005000 004800 004000
    003800 003000 002800 002000 001800 001000 000800 000000
    158000 148000 178000 168000 118000 108000 138000 128000
    1D8000 1C8000 1F8000 1E8000 198000 188000 1B8000 1A8000
    0AC000 0A4000 0BC000 0B4000 08C000 084000 09C000 094000
    0EC000 0E4000 0FC000 0F4000 0CC000 0C4000 0DC000 0D4000
    560000 520000 5E0000 5A0000 460000 420000 4E0000 4A0000
    760000 720000 7E0000 7A0000 660000 620000 6E0000 6A0000
    2B0000 290000 2F0000 2D0000 230000 210000 270000 250000
    3B0000 390000 3F0000 3D0000 330000 310000 370000 350000
    015800 014800 017800 016800 011800 010800 013800 012800
    01D800 01C800 01F800 01E800 019800 018800 01B800 01A800
    005800 004800 007800 006800 001800 000800 003800 002800
    00D800 00C800 00F800 00E800 009800 008800 00B800 00A800
    056000 052000 05E000 05A000 046000 042000 04E000 04A000
    076000 072000 07E000 07A000 066000 062000 06E000 06A000
    02B000 029000 02F000 02D000 023000 021000 027000 025000
    03B000 039000 03F000 03D000 033000 031000 037000 035000
    """.split(whereSeparator: { $0.isWhitespace }).map { UInt32($0, radix: 16)! }

    func testAllCompandingWordsMatchVendorListing() {
        XCTAssertEqual(expected.count, 256)
        XCTAssertEqual(DSP56K.compandingROM, expected)
    }

    func testCompatibilityAndNativeOverlaysAreReadOnlyAndSwitchable() {
        var dsp = DSP56K(externalWords: 65536)
        dsp.memoryEnabled = true
        for legacy in [true, false, true] {
            if legacy { dsp.launch(chipMode: 0) } else { dsp.launchNative(chipMode: 0) }
            dsp.writeRegister(DSP56K.omr, 0)
            for index in 0..<256 {
                dsp.writeWord(DSP56K.xMemory, UInt32(0x100 + index), UInt32(index + 1))
            }
            dsp.writeRegister(DSP56K.omr, 4)
            for index in 0..<256 {
                let address = UInt32(0x100 + index)
                let word = legacy ? expected[index] : DSP56K.arctangentROM[index]
                XCTAssertEqual(dsp.readWord(DSP56K.xMemory, address), word)
                XCTAssertEqual(dsp.readWord(DSP56K.yMemory, address), DSP56K.sineROM[index])
                dsp.writeWord(DSP56K.xMemory, address, 0xABCDEF)
                XCTAssertEqual(dsp.readWord(DSP56K.xMemory, address), word)
            }
            dsp.writeRegister(DSP56K.omr, 0)
            for index in 0..<256 {
                XCTAssertEqual(dsp.readWord(DSP56K.xMemory, UInt32(0x100 + index)), UInt32(index + 1))
            }
            dsp.powerOnReset()
            XCTAssertEqual(dsp.registerBank[DSP56K.omr] & 4, 0)
        }
    }

    func testBootstrapCompletionKeepsCompatibilityROMAndInstructionReadsIt() {
        var dsp = DSP56K()
        dsp.launch(chipMode: 1)
        // move x:>$100,x0
        for word: UInt32 in [0x44F000, 0x100] {
            for register in 5...7 {
                dsp.writeHI(UInt8(truncatingIfNeeded: word >> (8 * (7 - register))), register: register)
            }
        }
        dsp.writeHI(8, register: 0)
        XCTAssertTrue(dsp.isRunning)
        XCTAssertEqual(dsp.chipMode, 2)
        dsp.writeRegister(DSP56K.omr, 4)
        dsp.executeInstruction()
        XCTAssertNil(dsp.executionFault)
        XCTAssertEqual(dsp.registerBank[DSP56K.x0], expected[0])
        dsp.launchNative(chipMode: 0)
        dsp.writeRegister(DSP56K.omr, 4)
        dsp.executeInstruction()
        XCTAssertNil(dsp.executionFault)
        XCTAssertEqual(dsp.registerBank[DSP56K.x0], DSP56K.arctangentROM[0])
    }
}
