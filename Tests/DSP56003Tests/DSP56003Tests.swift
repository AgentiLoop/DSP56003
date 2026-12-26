import XCTest
import DSP56003

final class DSP56003Tests: XCTestCase {
    private func machine(_ words: [UInt32]) -> DSP56K {
        var dsp = DSP56K()
        for (address, word) in words.enumerated() { dsp.writeWord(DSP56K.pMemory, UInt32(address), word) }
        dsp.launch(chipMode: 0)
        return dsp
    }

    private func send(_ word: UInt32, to dsp: inout DSP56K) {
        for register in 5...7 { dsp.writeHI(UInt8(truncatingIfNeeded: word >> (8 * (7 - register))), register: register) }
    }

    func testResetAndPublicRegisterBank() {
        let dsp = DSP56K()
        XCTAssertFalse(dsp.isRunning)
        XCTAssertEqual(dsp.registerBank.count, 64)
        XCTAssertEqual(dsp.registerBank[DSP56K.sr], 0x300)
        for n in 0..<8 { XCTAssertEqual(dsp.registerBank[DSP56K.m0 + n], 0xFFFF) }
        var bank = RegisterBank()
        bank[4] = 0x123456
        var copy = bank
        copy[4] = 7
        XCTAssertEqual(bank[4], 0x123456)
        XCTAssertNotEqual(copy, bank)
    }

    func testFullProgramRAMAndDevelopmentMode() {
        var dsp = DSP56K(externalWords: 65536)
        dsp.memoryEnabled = true
        dsp.writeWord(DSP56K.pMemory, 0x11FF, 0xABCDEF)
        XCTAssertEqual(dsp.programWord(0x11FF), 0xABCDEF)
        dsp.launchNative(chipMode: 3)
        XCTAssertEqual(dsp.programWord(0x11FF), 0)
        dsp.writeWord(DSP56K.pMemory, 0x11FF, 0x123456)
        dsp.launchNative(chipMode: 0)
        XCTAssertEqual(dsp.programWord(0x11FF), 0xABCDEF)
        dsp.launchNative(chipMode: 2)
        XCTAssertEqual(dsp.programCounter, 0xE000)
    }

    func testYDisableAndROMOverlay() {
        var dsp = DSP56K(externalWords: 65536)
        dsp.memoryEnabled = true
        dsp.writeWord(DSP56K.yMemory, 7, 11)
        dsp.writeRegister(DSP56K.omr, 8)
        dsp.writeWord(DSP56K.yMemory, 7, 22)
        XCTAssertEqual(dsp.readWord(DSP56K.yMemory, 7), 22)
        dsp.writeRegister(DSP56K.omr, 4)
        XCTAssertEqual(dsp.readWord(DSP56K.yMemory, 7), 11)
        XCTAssertEqual(dsp.readWord(DSP56K.xMemory, 0x101), 0x03AA60)
        XCTAssertEqual(dsp.readWord(DSP56K.xMemory, 0x1FF), 0xE3DF17)
        XCTAssertEqual(dsp.readWord(DSP56K.yMemory, 0x140), 0x7FFFFF)
        XCTAssertEqual(dsp.readWord(DSP56K.yMemory, 0x1C0), 0x800000)
        dsp.writeWord(DSP56K.xMemory, 0x101, 0)
        XCTAssertEqual(dsp.readWord(DSP56K.xMemory, 0x101), 0x03AA60)
        XCTAssertNotEqual(DSP56K.compandingROM, DSP56K.arctangentROM)
    }

    func testNonPowerOfTwoExternalMemoryAndMasking() {
        var dsp = DSP56K(externalWords: 1000)
        dsp.memoryEnabled = true
        dsp.writeWord(DSP56K.xMemory, 1000, 0xAB123456)
        XCTAssertEqual(dsp.readWord(DSP56K.yMemory, 2000), 0x123456)
        dsp.memoryEnabled = false
        XCTAssertEqual(dsp.readWord(DSP56K.xMemory, 1000), 0)
        dsp.memoryEnabled = true
        XCTAssertEqual(dsp.readWord(DSP56K.xMemory, 1000), 0)
    }

    func testHostBootstrapRequires56003ModeFive() {
        var dsp = DSP56K()
        dsp.launch(chipMode: 5)
        XCTAssertFalse(dsp.isRunning)
        XCTAssertEqual(dsp.registerBank[DSP56K.omr] & 0x13, 0x11)
        send(0x244000, to: &dsp)
        send(0x200013, to: &dsp)
        dsp.writeHI(8, register: 0)
        XCTAssertTrue(dsp.isRunning)
        XCTAssertEqual(dsp.chipMode, 0)
        XCTAssertEqual(dsp.programWord(0), 0x244000)
        dsp.tick(clocks: 4)
        XCTAssertEqual(dsp.registerBank[DSP56K.x0], 0x400000)
        XCTAssertEqual(dsp.programCounter, 2)
        XCTAssertNil(dsp.executionFault)
    }

    func testHostBootstrapLoadsAll4608Words() {
        var dsp = DSP56K()
        dsp.launchNative(chipMode: 5)
        for n in 0..<4608 { send(UInt32(n), to: &dsp) }
        XCTAssertTrue(dsp.isRunning)
        XCTAssertEqual(dsp.programWord(4607), 4607)
        XCTAssertEqual(dsp.registerBank[DSP56K.r0], 4608)
    }

    func testEPROMModesLoadLittleEndianBytes() {
        for mode: UInt32 in [1,7] {
            var dsp = DSP56K(externalWords: 65536)
            dsp.memoryEnabled = true
            let start: UInt32 = mode == 1 ? 0xC000 : 0x8000
            dsp.writeWord(DSP56K.pMemory, start, 0x56)
            dsp.writeWord(DSP56K.pMemory, start + 1, 0x34)
            dsp.writeWord(DSP56K.pMemory, start + 2, 0x12)
            dsp.writeWord(DSP56K.pMemory, start + 13823, 0xAB)
            dsp.launchNative(chipMode: mode)
            XCTAssertEqual(dsp.programWord(0), 0x123456)
            XCTAssertEqual(dsp.programWord(4607), 0xAB0000)
            XCTAssertTrue(dsp.isRunning)
            XCTAssertEqual(dsp.chipMode, 0)
        }
    }

    func testHostDoubleBufferBothDirections() {
        var dsp = DSP56K()
        dsp.writeWord(DSP56K.xMemory, 0xFFE0, 1)
        XCTAssertEqual(dsp.readHI(2) & 7, 6)
        send(0x123456, to: &dsp)
        send(0xABCDEF, to: &dsp)
        XCTAssertEqual(dsp.readHI(2) & 2, 0)
        XCTAssertEqual(dsp.readWord(DSP56K.xMemory, 0xFFEB), 0x123456)
        XCTAssertEqual(dsp.readWord(DSP56K.xMemory, 0xFFEB), 0xABCDEF)
        XCTAssertEqual(dsp.readHI(2) & 6, 6)
        dsp.writeWord(DSP56K.xMemory, 0xFFEB, 0x123456)
        dsp.writeWord(DSP56K.xMemory, 0xFFEB, 0xABCDEF)
        XCTAssertEqual(dsp.readWord(DSP56K.xMemory, 0xFFE9) & 2, 0)
        XCTAssertEqual(dsp.readHI(5), 0x12)
        XCTAssertEqual(dsp.readHI(6), 0x34)
        XCTAssertEqual(dsp.readHI(7), 0x56)
        XCTAssertEqual(dsp.readHI(5), 0xAB)
        XCTAssertEqual(dsp.readHI(6), 0xCD)
        XCTAssertEqual(dsp.readHI(7), 0xEF)
        XCTAssertEqual(dsp.readHI(2) & 1, 0)
    }

    func testHostFlagsAndRequests() {
        var dsp = DSP56K()
        dsp.writeWord(DSP56K.xMemory, 0xFFE8, 0x18)
        dsp.writeHI(0x1A, register: 0)
        XCTAssertEqual(dsp.readHI(2) & 0x98, 0x98)
        XCTAssertEqual(dsp.readWord(DSP56K.xMemory, 0xFFE9) & 0x18, 0x18)
        XCTAssertTrue(dsp.hostInterruptPending)
        dsp.writeHI(0x22, register: 0)
        XCTAssertTrue(dsp.dmaPending)
        XCTAssertTrue(dsp.dmaPendingInPlace)
        XCTAssertEqual(dsp.hostMode, 1)
        XCTAssertEqual(dsp.requestEnables, 2)
    }

    func testImmediateAndRegisterMoves() {
        var dsp = machine([0x248000, 0x301200, 0x208E00, 0x44F400, 0x123456])
        dsp.tick(clocks: 8)
        XCTAssertNil(dsp.executionFault)
        XCTAssertEqual(dsp.registerBank[DSP56K.x0], 0x123456)
        XCTAssertEqual(dsp.registerBank[DSP56K.r0], 0x12)
        XCTAssertEqual(dsp.registerBank[DSP56K.a1], 0x800000)
        XCTAssertEqual(dsp.registerBank[DSP56K.a2], 0xFF)
        XCTAssertEqual(dsp.registerBank[DSP56K.a0], 0)
        XCTAssertEqual(dsp.programCounter, 5)
    }

    func testParallelMoveReadsOldALUSourceAndDestination() {
        // ADD X0,A with #$40,X0: ALU must see the OLD X0.
        var dsp = machine([0x244040, 0x21C440])
        dsp.writeRegister(DSP56K.x0, 0x100000)
        dsp.writeRegister(DSP56K.a, 0x200000)
        dsp.executeInstruction()
        XCTAssertEqual(dsp.registerBank[DSP56K.a1], 0x300000)
        XCTAssertEqual(dsp.registerBank[DSP56K.x0], 0x400000)
        // ADD X0,A with A,X0: move must see the OLD A.
        dsp.executeInstruction()
        XCTAssertEqual(dsp.registerBank[DSP56K.a1], 0x700000)
        XCTAssertEqual(dsp.registerBank[DSP56K.x0], 0x300000)
    }

    func testFractionalMultiplyAccumulateAndRounding() {
        var dsp = machine([0x2000A0, 0x2000A2, 0x2000A5])
        dsp.writeRegister(DSP56K.x0, 0x400000)
        dsp.writeRegister(DSP56K.x1, 0x400000)
        dsp.executeInstruction()
        XCTAssertEqual(dsp.registerBank[DSP56K.a1], 0x200000)
        dsp.executeInstruction()
        XCTAssertEqual(dsp.registerBank[DSP56K.a1], 0x400000)
        dsp.executeInstruction()
        XCTAssertEqual(dsp.registerBank[DSP56K.a1], 0xE00000)
        XCTAssertEqual(dsp.registerBank[DSP56K.a2], 0xFF)
    }

    func testCarryOverflowAnd56BitWrap() {
        var dsp = machine([0x200010]) // ADD B,A
        dsp.writeRegister(DSP56K.a2, 0x7F)
        dsp.writeRegister(DSP56K.a1, 0xFFFFFF)
        dsp.writeRegister(DSP56K.a0, 0xFFFFFF)
        dsp.writeRegister(DSP56K.b0, 1)
        dsp.executeInstruction()
        XCTAssertEqual(dsp.registerBank[DSP56K.a2], 0x80)
        XCTAssertEqual(dsp.registerBank[DSP56K.a1], 0)
        XCTAssertEqual(dsp.registerBank[DSP56K.sr] & 0x4A, 0x4A)
    }

    func testREPAndDO() {
        var rep = machine([0x0603A0, 0x200040])
        rep.writeRegister(DSP56K.x0, 0x100000)
        rep.writeRegister(DSP56K.lc, 17)
        for _ in 0..<4 { rep.executeInstruction() }
        XCTAssertEqual(rep.registerBank[DSP56K.a1], 0x300000)
        XCTAssertEqual(rep.registerBank[DSP56K.lc], 17)
        XCTAssertEqual(rep.programCounter, 2)
        var loop = machine([0x060380, 3, 0x200040, 0])
        loop.writeRegister(DSP56K.x0, 0x100000)
        for _ in 0..<7 { loop.executeInstruction() }
        XCTAssertEqual(loop.registerBank[DSP56K.a1], 0x300000)
        XCTAssertEqual(loop.programCounter, 4)
        XCTAssertEqual(loop.registerBank[DSP56K.sp], 0)
        XCTAssertEqual(loop.registerBank[DSP56K.sr] & DSP56K.loopFlag, 0)
    }

    func testCallsAndReturns() {
        var dsp = machine([0x0D0003, 0x0C0005, 0, 0x244000, 0x0C, 0])
        dsp.executeInstruction()
        XCTAssertEqual(dsp.programCounter, 3)
        XCTAssertEqual(dsp.registerBank[DSP56K.sp], 1)
        dsp.executeInstruction()
        dsp.executeInstruction()
        XCTAssertEqual(dsp.programCounter, 1)
        XCTAssertEqual(dsp.registerBank[DSP56K.sp], 0)
        dsp.executeInstruction()
        XCTAssertEqual(dsp.programCounter, 5)
    }

    func testLinearModuloAndReverseCarryAddressing() {
        for (modifier, start, increment, expected): (UInt32,UInt32,UInt32,UInt32) in [
            (0xFFFF, 0xFFFF, 1, 0), (3, 7, 1, 4), (0, 0, 0x8000, 0x8000)
        ] {
            var dsp = machine([0x204800]) // (R0)+N0
            dsp.writeRegister(DSP56K.m0, modifier)
            dsp.writeRegister(DSP56K.r0, start)
            dsp.writeRegister(DSP56K.n0, increment)
            dsp.executeInstruction()
            XCTAssertNil(dsp.executionFault)
            XCTAssertEqual(dsp.registerBank[DSP56K.r0], expected)
        }
    }

    func testLongImmediateMOVECAndProgramMOVEM() {
        var dsp = machine([0x05F439, 0, 0x070004, 0x07E185])
        dsp.writeRegister(DSP56K.x0, 0x123456)
        dsp.writeRegister(DSP56K.r0 + 1, 0)
        dsp.executeInstruction()
        XCTAssertEqual(dsp.registerBank[DSP56K.sr], 0)
        dsp.executeInstruction()
        XCTAssertEqual(dsp.programWord(0), 0x123456)
        dsp.executeInstruction()
        XCTAssertEqual(dsp.registerBank[DSP56K.x1], 0x123456)
    }

    func testGuestMOVEMPostincrementEncoding() {
        var dsp = machine([0x07588C, 0x07D885]) // A1,P:(R0)+; P:(R0)+,X1
        dsp.writeRegister(DSP56K.r0, 0x100)
        dsp.writeRegister(DSP56K.a1, 0x123456)
        dsp.writeWord(DSP56K.pMemory, 0x101, 0xABCDEF)
        dsp.executeInstruction()
        XCTAssertNil(dsp.executionFault)
        XCTAssertEqual(dsp.programWord(0x100), 0x123456)
        XCTAssertEqual(dsp.registerBank[DSP56K.r0], 0x101)
        dsp.executeInstruction()
        XCTAssertNil(dsp.executionFault)
        XCTAssertEqual(dsp.registerBank[DSP56K.x1], 0xABCDEF)
        XCTAssertEqual(dsp.registerBank[DSP56K.r0], 0x102)
        for word: UInt32 in [0x07580C, 0x07188C, 0x0758CC] {
            var rejected = machine([word])
            rejected.executeInstruction()
            XCTAssertNotNil(rejected.executionFault)
        }
    }

    func testWAITFastInterruptAndSTOPWake() {
        var dsp = machine([0x86, 0])
        dsp.writeWord(DSP56K.pMemory, 0x1E, 0x244000)
        dsp.writeWord(DSP56K.pMemory, 0x1F, 0)
        dsp.executeInstruction()
        XCTAssertTrue(dsp.waitingForInterrupt)
        dsp.latchInterrupt(DSP56K.vecNonMaskable, true)
        dsp.executeInstruction()
        dsp.executeInstruction()
        XCTAssertFalse(dsp.waitingForInterrupt)
        XCTAssertEqual(dsp.registerBank[DSP56K.x0], 0x400000)
        XCTAssertEqual(dsp.programCounter, 1)
        XCTAssertEqual(dsp.registerBank[DSP56K.sp], 0)
        var stopped = machine([0x87, 0x244000])
        stopped.executeInstruction()
        stopped.executeInstruction()
        XCTAssertTrue(stopped.stopped)
        stopped.latchInterrupt(DSP56K.vecLineA, true)
        stopped.executeInstruction()
        XCTAssertFalse(stopped.stopped)
        XCTAssertEqual(stopped.registerBank[DSP56K.x0], 0x400000)
    }

    func testTickBudgetSplitMatchesWhole() {
        var whole = machine([0x244000, 0x200040, 0x0C0001])
        var split = whole
        whole.tick(clocks: 100)
        for _ in 0..<100 { split.tick(clocks: 1) }
        XCTAssertEqual(whole.registerBank, split.registerBank)
        XCTAssertEqual(whole.programCounter, split.programCounter)
    }

    func testUnsupportedInstructionHasDiagnostic() {
        var dsp = machine([0xFFFFFF])
        dsp.executeInstruction()
        XCTAssertNotNil(dsp.executionFault)
        XCTAssertEqual(dsp.faultAddress, 0)
        XCTAssertEqual(dsp.faultInstruction, 0xFFFFFF)
        XCTAssertFalse(dsp.isRunning)
        XCTAssertEqual(dsp.programCounter, 0)
    }

    func testFaultDoesNotCommitParallelMemoryWrite() {
        // Supported X0 -> X:0 move combined with a reserved ALU operation.
        var dsp = machine([0x440008])
        dsp.writeRegister(DSP56K.x0, 0x123456)
        dsp.executeInstruction()
        XCTAssertNotNil(dsp.executionFault)
        XCTAssertEqual(dsp.readWord(DSP56K.xMemory, 0), 0)
    }

    func testRejectedALUDoesNotAdvanceAddressOrWriteMemory() {
        var rejected = 0
        for status: UInt32 in [0x300, 0x700, 0x4300] {
            for operation: UInt32 in 0..<256 {
                var dsp = machine([0x445800 | operation])
                dsp.writeRegister(DSP56K.sr, status)
                dsp.writeRegister(DSP56K.x0, 0x123456)
                dsp.writeRegister(DSP56K.r0, 7)
                let registers = dsp.registerBank
                dsp.executeInstruction()
                if dsp.executionFault != nil {
                    rejected += 1
                    XCTAssertEqual(dsp.registerBank, registers)
                    XCTAssertEqual(dsp.readWord(DSP56K.xMemory, 7), 0)
                    XCTAssertEqual(dsp.programCounter, 0)
                }
            }
        }
        XCTAssertGreaterThan(rejected, 0)
    }

    func testRejectedALUDoesNotConsumeOrPublishHostData() {
        for instruction: UInt32 in [0x44D808, 0x445808] {
            var dsp = machine([instruction])
            dsp.writeRegister(DSP56K.r0, 0xFFEB)
            dsp.writeRegister(DSP56K.x0, 0x123456)
            send(0xABCDEF, to: &dsp)
            let registers = dsp.registerBank
            let status = dsp.readHI(2)
            dsp.executeInstruction()
            XCTAssertNotNil(dsp.executionFault)
            XCTAssertEqual(dsp.registerBank, registers)
            XCTAssertEqual(dsp.readHI(2), status)
            XCTAssertEqual(dsp.readWord(DSP56K.xMemory, 0xFFE9) & 1, 1)
            XCTAssertEqual(dsp.readWord(DSP56K.xMemory, 0xFFEB), 0xABCDEF)
        }
    }

    func testRejectedParallelMoveDoesNotCommitALU() {
        for instruction: UInt32 in [0x888040, 0x408040, 0x44F140] {
            var dsp = machine([instruction])
            dsp.writeRegister(DSP56K.x0, 0x100000)
            dsp.writeRegister(DSP56K.a, 0x200000)
            let registers = dsp.registerBank
            dsp.executeInstruction()
            XCTAssertNotNil(dsp.executionFault)
            XCTAssertEqual(dsp.registerBank, registers)
            XCTAssertEqual(dsp.programCounter, 0)
        }
    }

    func testSuccessfulParallelStoreKeepsAddressUpdateAndOldAccumulator() {
        var dsp = machine([0x565840])
        dsp.writeRegister(DSP56K.x0, 0x100000)
        dsp.writeRegister(DSP56K.a, 0x200000)
        dsp.writeRegister(DSP56K.r0, 7)
        dsp.executeInstruction()
        XCTAssertNil(dsp.executionFault)
        XCTAssertEqual(dsp.readWord(DSP56K.xMemory, 7), 0x200000)
        XCTAssertEqual(dsp.registerBank[DSP56K.a1], 0x300000)
        XCTAssertEqual(dsp.registerBank[DSP56K.r0], 8)
    }
}
