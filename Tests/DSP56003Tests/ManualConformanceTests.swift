import XCTest
import DSP56003

/// UM = DSP56000/DSP56001 User's Manual (1990); FM = DSP56000 Family Manual (1995).
final class ManualConformanceTests: XCTestCase {
    private func start(_ program: [UInt32]) -> DSP56K {
        var dsp = DSP56K()
        dsp.launch(chipMode: 0)
        for (n, word) in program.enumerated() { dsp.writeWord(DSP56K.pMemory, UInt32(n), word) }
        return dsp
    }

    /// FM §7.3: a JSR in a vector clears LF, T and scaling, and masks its own level and below.
    func testLongInterruptMasksItsOwnLevelAndClearsScaling() {
        for level: UInt32 in 0...2 {
            var dsp = start([0, 0])
            dsp.writeWord(DSP56K.pMemory, 8, 0x0D0060) // IRQA: JSR $60
            dsp.writeWord(DSP56K.pMemory, 0x60, 4) // RTI
            dsp.writeWord(DSP56K.xMemory, 0xFFFF, level + 1)
            dsp.writeRegister(DSP56K.sr, 0xC01)
            dsp.latchInterrupt(DSP56K.vecLineA, true)
            dsp.executeInstruction()
            XCTAssertEqual(dsp.programCounter, 0x60)
            XCTAssertEqual(dsp.registerBank[DSP56K.sr], (level + 1) << 8 | 1)
            dsp.executeInstruction()
            XCTAssertEqual(dsp.programCounter, 0)
            XCTAssertEqual(dsp.registerBank[DSP56K.sr], 0xC01)
            XCTAssertNil(dsp.executionFault)
        }
    }

    func testNonmaskableLongInterruptMasksEverything() {
        var dsp = start([0, 0])
        dsp.writeWord(DSP56K.pMemory, 6, 0x0D0060) // SWI: JSR $60
        dsp.writeRegister(DSP56K.sr, 0)
        dsp.latchInterrupt(DSP56K.vecSoftwareInterrupt, true)
        dsp.executeInstruction()
        XCTAssertEqual(dsp.registerBank[DSP56K.sr], 0x300)
    }

    func testOnlyAHigherLevelInterruptsALongInterrupt() {
        for (other, nested) in [(UInt32(1), false), (2, true)] {
            var dsp = start([0, 0])
            dsp.writeWord(DSP56K.pMemory, 8, 0x0D0060) // IRQA, level 0
            dsp.writeWord(DSP56K.pMemory, 10, 0x0D0070) // IRQB
            dsp.writeWord(DSP56K.xMemory, 0xFFFF, 1 | other << 3)
            dsp.writeRegister(DSP56K.sr, 0)
            dsp.latchInterrupt(DSP56K.vecLineA, true)
            dsp.executeInstruction()
            dsp.latchInterrupt(DSP56K.vecLineB, true)
            dsp.executeInstruction()
            XCTAssertEqual(dsp.programCounter, nested ? 0x70 : 0x61)
        }
    }

    /// FM §4.4.2.2.1: an Nn that is a multiple of the block size moves Rn by whole blocks.
    func testModuloOffsetOfWholeBlocksMovesLinearly() {
        // (address mode, N0, expected R0); M = 21, so the block is 32 words.
        let cases: [(UInt32, UInt32, UInt32)] = [
            (1, 32, 107), (1, 64, 139), (1, 0xFFE0, 43), (0, 32, 43), (0, 64, 11),
            (1, 15, 69), (0, 15, 81), // within one buffer: wraps, as in FM Figure 4-13
        ]
        for (mode, offset, expected) in cases {
            var dsp = start([0x44C000 | mode << 11]) // MOVE X:(R0)+-N0,X0
            dsp.writeRegister(DSP56K.r0, 75)
            dsp.writeRegister(DSP56K.n0, offset)
            dsp.writeRegister(DSP56K.m0, 20)
            dsp.executeInstruction()
            XCTAssertNil(dsp.executionFault)
            XCTAssertEqual(dsp.registerBank[DSP56K.r0], expected, "mode \(mode) N0 \(offset)")
        }
    }

    /// FM §4.4.2.2.1: outside the buffer, N0 = 0 still applies modulo arithmetic (6 becomes 0).
    func testModuloZeroOffsetStillWraps() {
        var dsp = start([0x44C800]) // MOVE X:(R0)+N0,X0
        dsp.writeRegister(DSP56K.r0, 6)
        dsp.writeRegister(DSP56K.n0, 0)
        dsp.writeRegister(DSP56K.m0, 5)
        dsp.executeInstruction()
        XCTAssertEqual(dsp.registerBank[DSP56K.r0], 0)
    }

    /// UM §3.3.5.2: the DSP56001 bootstrap program enters mode 2, then jumps to P:$0000.
    func testDSP56001BootstrapEndsInModeTwo() {
        for flagFirst in [false, true] {
            var dsp = DSP56K()
            if flagFirst { dsp.writeHI(8, register: 0) }
            dsp.launch(chipMode: 1)
            if !flagFirst { dsp.writeHI(8, register: 0) }
            XCTAssertTrue(dsp.isRunning)
            XCTAssertEqual(dsp.chipMode, 2)
            XCTAssertEqual(dsp.registerBank[DSP56K.omr] & 0x13, 2)
            XCTAssertEqual(dsp.programCounter, 0)
        }
    }

    /// UM §10.2.3.3.1: the DSP56001 has five host vector bits.
    func testHostVectorWidth() {
        var dsp = DSP56K()
        dsp.launch(chipMode: 0)
        dsp.writeHI(0xFF, register: 1)
        XCTAssertEqual(dsp.readHI(1), 0x9F)
        dsp.powerOnReset()
        dsp.launchNative(chipMode: 0)
        dsp.writeHI(0xFF, register: 1)
        XCTAssertEqual(dsp.readHI(1), 0xBF)
    }

    /// UM Tables 8-7 and 8-8: STOP leaves IVR and HCR alone; RESET restores both.
    func testStopKeepsVectorAndHostControl() {
        for (instruction, vector, control) in [(UInt32(0x87), UInt8(0x55), UInt32(0x1C)), (0x84, 0x0F, 0)] {
            var dsp = start([instruction])
            dsp.writeWord(DSP56K.xMemory, 0xFFE8, 0x1C)
            dsp.writeHI(0x55, register: 3)
            dsp.writeHI(0x1B, register: 0)
            dsp.executeInstruction()
            XCTAssertEqual(dsp.readHI(3), vector)
            XCTAssertEqual(dsp.readWord(DSP56K.xMemory, 0xFFE8), control)
            XCTAssertEqual(dsp.readHI(0), 0)
            XCTAssertEqual(dsp.readHI(1), 0x12)
            XCTAssertEqual(dsp.readHI(2), 6 | UInt8(control & 0x18))
        }
    }
}
