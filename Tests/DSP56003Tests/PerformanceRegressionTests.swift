import XCTest
@testable import DSP56003

final class PerformanceRegressionTests: XCTestCase {
    func testHostInterruptBecomesPendingAfterQuietInstruction() {
        var dsp = DSP56K()
        dsp.launchNative(chipMode: 0)
        dsp.writeRegister(DSP56K.sr, 0)
        dsp.writeWord(0, 0xFFFF, 3 << 10)
        dsp.writeWord(0, 0xFFE8, 1)
        dsp.writeWord(2, 0, 0)
        dsp.writeWord(2, UInt32(DSP56K.vecHostReceive * 2), 0x241200)
        dsp.executeInstruction()
        XCTAssertEqual(dsp.programCounter, 1)
        for (register, byte) in [(5, UInt8(0x12)), (6, 0x34), (7, 0x56)] {
            dsp.writeHI(byte, register: register)
        }
        dsp.executeInstruction()
        XCTAssertNil(dsp.executionFault)
        XCTAssertEqual(dsp.registerBank[DSP56K.x0], 0x120000)
        XCTAssertEqual(dsp.programCounter, 1)
    }

    func testParallelMoveDoesNotMutateRetainedRegisterSnapshot() {
        for word: UInt32 in [0x240100, 0x240113, 0x200003] {
            var dsp = DSP56K()
            dsp.launchNative(chipMode: 0)
            dsp.writeRegister(DSP56K.a, 0x123456)
            dsp.writeRegister(DSP56K.b, 0x654321)
            dsp.writeWord(2, 0, word)
            let retained = dsp.registerBank
            let original = Array(retained)
            dsp.executeInstruction()
            XCTAssertNil(dsp.executionFault)
            XCTAssertEqual(Array(retained), original)
            XCTAssertEqual(dsp.registerBank[DSP56K.b1], 0x654321)
            if word == 0x240113 {
                XCTAssertEqual(dsp.registerBank[DSP56K.a1], 0)
                XCTAssertEqual(dsp.registerBank[DSP56K.x0], 0x010000)
            } else {
                XCTAssertEqual(dsp.registerBank[DSP56K.a1], 0x123456)
            }
        }
    }
}
