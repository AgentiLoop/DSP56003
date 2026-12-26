import XCTest
import DSP56003

final class AddressUpdateTests: XCTestCase {
    func testLUAAllSourcesDestinationsAndModes() {
        // DSP56000 Family Manual A-148–149: source Rn is not updated.
        for n in 0..<8 {
            for destination in 0..<16 {
                for mode in 0..<4 {
                    var dsp = DSP56K()
                    let word = UInt32(0x044010 | (mode << 11) | (n << 8) | destination)
                    dsp.writeWord(DSP56K.pMemory, 0, word)
                    dsp.launch(chipMode: 0)
                    dsp.writeRegister(DSP56K.r0 + n, 100)
                    dsp.writeRegister(DSP56K.n0 + n, 5)
                    let before = dsp.registerBank
                    dsp.executeInstruction()
                    XCTAssertNil(dsp.executionFault)
                    let expected: UInt32 = [95, 105, 99, 101][mode]
                    for r in 0..<64 {
                        XCTAssertEqual(dsp.registerBank[r], r == DSP56K.r0 + destination ? expected : before[r])
                    }
                    XCTAssertEqual(dsp.programCounter, 1)
                    XCTAssertEqual(dsp.instructionCycles, 4)
                }
            }
        }
    }

    func testLUAModuloReverseCarryAndGuestEncoding() {
        for (word, modifier, start, offset, expected): (UInt32, UInt32, UInt32, UInt32, UInt32) in [
            (0x044F17, 0xFFFF, 0xFFFF, 1, 0),
            (0x044F17, 3, 7, 1, 4),
            (0x044F17, 0, 0, 0x8000, 0x8000),
            (0x044F17, 0xFFFF, 0, 0xFFFF, 0xFFFF)
        ] {
            var dsp = DSP56K()
            dsp.writeWord(DSP56K.pMemory, 0, word)
            dsp.launch(chipMode: 0)
            dsp.writeRegister(DSP56K.r0 + 7, start)
            dsp.writeRegister(DSP56K.n0 + 7, offset)
            dsp.writeRegister(DSP56K.m0 + 7, modifier)
            dsp.executeInstruction()
            XCTAssertNil(dsp.executionFault)
            XCTAssertEqual(dsp.registerBank[DSP56K.r0 + 7], expected)
            XCTAssertEqual(dsp.registerBank[DSP56K.n0 + 7], offset)
        }
    }
    func testMoveAddressWritesReachTheAGUAfterOneInstruction() {
        // DSP56000 Family Manual A.9.6: data-register reads see the new value,
        // but the immediately following address calculation sees the old value.
        for (setup, register, old, new, first, second): ([UInt32], Int, UInt32, UInt32, UInt32, UInt32) in [
            ([0x302000], DSP56K.r0, 0x10, 0x20, 0x10, 0x20),
            ([0x380300], DSP56K.n0, 1, 3, 0x11, 0x13),
            ([0x0503A0], DSP56K.m0, 0xFFFF, 3, 0x14, 0x10)
        ] {
            var dsp = DSP56K()
            let field: UInt32 = register == DSP56K.r0 ? 32 : 40
            let words = setup + [0x44C000 | (field << 8), 0x45C000 | (field << 8)]
            for (i, word) in words.enumerated() { dsp.writeWord(DSP56K.pMemory, UInt32(i), word) }
            dsp.launch(chipMode: 0)
            dsp.writeRegister(DSP56K.r0, register == DSP56K.m0 ? 0x13 : 0x10)
            dsp.writeRegister(DSP56K.n0, 1)
            dsp.writeRegister(register, old)
            dsp.writeWord(DSP56K.xMemory, first, 0x123456)
            dsp.writeWord(DSP56K.xMemory, second, 0x654321)
            dsp.executeInstruction()
            XCTAssertEqual(dsp.registerBank[register], new)
            dsp.executeInstruction()
            XCTAssertEqual(dsp.registerBank[DSP56K.x0], 0x123456, "register \(register)")
            dsp.executeInstruction()
            XCTAssertEqual(dsp.registerBank[DSP56K.x1], 0x654321, "register \(register)")
            XCTAssertNil(dsp.executionFault)
        }
    }

    func testMOVEPAddressWriteIsAvailableImmediately() {
        var dsp = DSP56K()
        // movep x:$ffe5,r0; move x:(r0),x0
        for (i, word): (Int, UInt32) in [0x085025, 0x44E000].enumerated() {
            dsp.writeWord(DSP56K.pMemory, UInt32(i), word)
        }
        dsp.launch(chipMode: 0)
        dsp.writeRegister(DSP56K.r0, 0x10)
        dsp.writeWord(DSP56K.xMemory, 0xFFE5, 0x20)
        dsp.writeWord(DSP56K.xMemory, 0x20, 0x123456)
        dsp.executeInstruction()
        dsp.executeInstruction()
        XCTAssertEqual(dsp.registerBank[DSP56K.x0], 0x123456)
        XCTAssertNil(dsp.executionFault)
    }
    func testMoveFormsDelayAddressGenerationButNotRegisterReads() {
        for setup: [UInt32] in [
            [0x223000],           // move r1,r0
            [0x60F400, 0x20],     // move #$20,r0
            [0x078A10],           // movem p:$a,r0
            [0x0450A0],           // movec m0,r0
            [0x044910]            // lua (r1)+n1,r0
        ] {
            var dsp = DSP56K()
            let words = setup + [0x44E000, 0x45E000]
            for (i, word) in words.enumerated() { dsp.writeWord(DSP56K.pMemory, UInt32(i), word) }
            dsp.writeWord(DSP56K.pMemory, 10, 0x20)
            dsp.launch(chipMode: 0)
            dsp.writeRegister(DSP56K.r0, 0x10)
            dsp.writeRegister(DSP56K.r0 + 1, 0x20)
            dsp.writeRegister(DSP56K.n0 + 1, 0)
            dsp.writeRegister(DSP56K.m0, 0x20)
            dsp.writeWord(DSP56K.xMemory, 0x10, 0x123456)
            dsp.writeWord(DSP56K.xMemory, 0x20, 0x654321)
            dsp.executeInstruction()
            XCTAssertEqual(dsp.registerBank[DSP56K.r0], 0x20)
            dsp.executeInstruction()
            XCTAssertEqual(dsp.registerBank[DSP56K.x0], 0x123456)
            dsp.executeInstruction()
            XCTAssertEqual(dsp.registerBank[DSP56K.x1], 0x654321)
            XCTAssertNil(dsp.executionFault)
        }
        var dsp = DSP56K()
        // move #$20,r0; move r0,x0
        dsp.writeWord(DSP56K.pMemory, 0, 0x302000)
        dsp.writeWord(DSP56K.pMemory, 1, 0x220400)
        dsp.launch(chipMode: 0)
        dsp.executeInstruction()
        dsp.executeInstruction()
        XCTAssertEqual(dsp.registerBank[DSP56K.x0], 0x20)
    }

    func testAddressDelayCrossesDOLoopBoundaryAndResetClearsIt() {
        var dsp = DSP56K()
        // do #2,$3; move x:(r0),x0; move #$20,r0
        let words: [UInt32] = [0x060280, 3, 0x44E000, 0x302000, 0x45E000]
        for (i, word) in words.enumerated() { dsp.writeWord(DSP56K.pMemory, UInt32(i), word) }
        dsp.launch(chipMode: 0)
        dsp.writeRegister(DSP56K.r0, 0x10)
        dsp.writeWord(DSP56K.xMemory, 0x10, 0x123456)
        dsp.writeWord(DSP56K.xMemory, 0x20, 0x654321)
        for _ in 0..<4 { dsp.executeInstruction() }
        XCTAssertEqual(dsp.registerBank[DSP56K.x0], 0x123456)
        dsp.executeInstruction()
        dsp.executeInstruction()
        XCTAssertEqual(dsp.registerBank[DSP56K.x1], 0x654321)
        XCTAssertNil(dsp.executionFault)

        dsp.writeWord(DSP56K.pMemory, 0, 0x302000)
        dsp.launch(chipMode: 0)
        dsp.writeRegister(DSP56K.r0, 0x10)
        dsp.executeInstruction()
        dsp.powerOnReset()
        dsp.writeWord(DSP56K.pMemory, 0, 0x44E000)
        dsp.launch(chipMode: 0)
        dsp.executeInstruction()
        XCTAssertEqual(dsp.registerBank[DSP56K.x0], 0x654321)
        XCTAssertNil(dsp.executionFault)
    }
}
