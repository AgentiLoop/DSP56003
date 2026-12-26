import XCTest
@testable import DSP56003

final class DualMoveTests: XCTestCase {
    func testMACUsesOldOperandsWhileLoadingBothRings() {
        for accumulator in 0...1 {
            var dsp = DSP56K()
            dsp.launchNative(chipMode: 0)
            dsp.writeRegister(DSP56K.x0, 3)
            dsp.writeRegister(DSP56K.y0, 5)
            dsp.writeRegister(DSP56K.a0 + accumulator, 7)
            dsp.writeRegister(DSP56K.m0, 31)
            dsp.writeRegister(DSP56K.m0 + 4, 31)
            dsp.writeRegister(DSP56K.r0, 31)
            dsp.writeRegister(DSP56K.r0 + 4, 31)
            dsp.writeWord(0, 31, 11)
            dsp.writeWord(1, 31, 13)
            dsp.writeWord(2, 0, accumulator == 0 ? 0xF098D2 : 0xF098DA)
            dsp.executeInstruction()
            XCTAssertNil(dsp.executionFault)
            XCTAssertEqual(dsp.registerBank[DSP56K.a0 + accumulator], 37)
            XCTAssertEqual(dsp.registerBank[DSP56K.x0], 11)
            XCTAssertEqual(dsp.registerBank[DSP56K.y0], 13)
            XCTAssertEqual(dsp.registerBank[DSP56K.r0], 0)
            XCTAssertEqual(dsp.registerBank[DSP56K.r0 + 4], 0)
            XCTAssertEqual(dsp.instructionCycles, 2)
            XCTAssertEqual(dsp.programCounter, 1)
        }
    }

    // DSP56000UM A-204: 1wmm eeff WrrM MRRR, X and Y use opposite R banks.
    func testDirectionsAddressModesAndOppositeBanks() {
        for xBank in [0, 4] {
            for xMode in 0..<4 {
                for yMode in 0..<4 {
                    for direction in 0..<4 {
                        var dsp = DSP56K()
                        dsp.launchNative(chipMode: 0)
                        let xr = xBank + 1, yr = (xBank ^ 4) + 2
                        dsp.writeRegister(DSP56K.r0 + xr, 10)
                        dsp.writeRegister(DSP56K.r0 + yr, 20)
                        dsp.writeRegister(DSP56K.n0 + xr, 3)
                        dsp.writeRegister(DSP56K.n0 + yr, 5)
                        dsp.writeRegister(DSP56K.x1, 0x112233)
                        dsp.writeRegister(DSP56K.y1, 0x445566)
                        dsp.writeWord(0, 10, 0x778899)
                        dsp.writeWord(1, 20, 0xAABBCC)
                        let xLoad = direction & 1 != 0, yLoad = direction & 2 != 0
                        let word = UInt32(0x850000 | (yMode << 20) | (2 << 13) | (xMode << 11) | (xr << 8))
                            | (xLoad ? 0x008000 : 0) | (yLoad ? 0x400000 : 0)
                        dsp.writeWord(2, 0, word)
                        dsp.executeInstruction()
                        XCTAssertNil(dsp.executionFault)
                        XCTAssertEqual(dsp.registerBank[DSP56K.x1], xLoad ? 0x778899 : 0x112233)
                        XCTAssertEqual(dsp.registerBank[DSP56K.y1], yLoad ? 0xAABBCC : 0x445566)
                        XCTAssertEqual(dsp.readWord(0, 10), xLoad ? 0x778899 : 0x112233)
                        XCTAssertEqual(dsp.readWord(1, 20), yLoad ? 0xAABBCC : 0x445566)
                        XCTAssertEqual(dsp.registerBank[DSP56K.r0 + xr], [10, 13, 9, 11][xMode])
                        XCTAssertEqual(dsp.registerBank[DSP56K.r0 + yr], [20, 25, 19, 21][yMode])
                    }
                }
            }
        }
    }
}
