import XCTest
import DSP56003

final class DebugInstructionTests: XCTestCase {
    private func machine(_ words: [UInt32]) -> DSP56K {
        var dsp = DSP56K()
        for (i, word) in words.enumerated() { dsp.writeWord(DSP56K.pMemory, UInt32(i), word) }
        dsp.launchNative(chipMode: 0)
        return dsp
    }

    func testEveryConditionAndFlagCombination() {
        for flags: UInt32 in 0..<128 {
            let c = flags & 1 != 0, v = flags & 2 != 0, z = flags & 4 != 0
            let n = flags & 8 != 0, u = flags & 16 != 0, e = flags & 32 != 0, l = flags & 64 != 0
            let normalized = z || (!u && !e)
            let expected = [!c, n == v, !z, !n, !normalized, !e, !l, !z && n == v,
                            c, n != v, z, n, normalized, e, l, z || n != v]
            for condition in 0..<16 {
                var dsp = machine([0x300 | UInt32(condition), 0x08])
                dsp.writeRegister(DSP56K.sr, 0x300 | flags)
                let before = dsp.registerBank
                dsp.executeInstruction()
                XCTAssertNil(dsp.executionFault)
                XCTAssertEqual(dsp.debugHalted, expected[condition])
                XCTAssertEqual(dsp.registerBank, before)
                XCTAssertEqual(dsp.programCounter, 1)
                XCTAssertEqual(dsp.instructionCycles, 4)
                dsp.executeInstruction()
                XCTAssertEqual(dsp.programCounter, expected[condition] ? 1 : 2)
                XCTAssertEqual(dsp.registerBank[DSP56K.a0], expected[condition] ? 0 : 1)
            }
        }
    }

    func testUnconditionalHaltPersistsAcrossHostAccessAndInterrupts() {
        var dsp = machine([0x200, 0x08])
        dsp.writeRegister(DSP56K.sr, 0x37F)
        let before = dsp.registerBank
        dsp.tick(clocks: 100)
        XCTAssertNil(dsp.executionFault)
        XCTAssertTrue(dsp.debugHalted)
        XCTAssertEqual(dsp.registerBank, before)
        XCTAssertEqual(dsp.programCounter, 1)
        XCTAssertEqual(dsp.instructionCycles, 4)
        dsp.writeHI(8, register: 0)
        _ = dsp.readHI(7)
        dsp.latchInterrupt(DSP56K.vecNonMaskable, true)
        dsp.tick(clocks: 100)
        dsp.executeInstruction()
        XCTAssertTrue(dsp.debugHalted)
        XCTAssertEqual(dsp.programCounter, 1)
        XCTAssertEqual(dsp.registerBank, before)
        dsp.latchInterrupt(DSP56K.vecNonMaskable, false)
        dsp.resumeFromDebug()
        dsp.tick(clocks: 1)
        XCTAssertFalse(dsp.debugHalted)
        XCTAssertEqual(dsp.programCounter, 2)
        XCTAssertEqual(dsp.registerBank[DSP56K.a0], 1)
    }

    func testResetAndRelaunchClearHalt() {
        var dsp = machine([0x200])
        dsp.executeInstruction()
        XCTAssertTrue(dsp.debugHalted)
        dsp.launchNative(chipMode: 0)
        XCTAssertFalse(dsp.debugHalted)
        dsp.executeInstruction()
        XCTAssertTrue(dsp.debugHalted)
        dsp.powerOnReset()
        XCTAssertFalse(dsp.debugHalted)
    }

    func testWholeAndSplitBudgetsHaltAtSameInstruction() {
        var whole = machine([0, 0x200, 0x08])
        var split = whole
        whole.tick(clocks: 12)
        for _ in 0..<12 { split.tick(clocks: 1) }
        XCTAssertTrue(whole.debugHalted)
        XCTAssertTrue(split.debugHalted)
        XCTAssertEqual(whole.programCounter, 2)
        XCTAssertEqual(whole.programCounter, split.programCounter)
        XCTAssertEqual(whole.registerBank, split.registerBank)
    }
}
