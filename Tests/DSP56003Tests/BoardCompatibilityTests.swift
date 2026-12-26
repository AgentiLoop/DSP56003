import XCTest
@testable import DSP56003

final class BoardCompatibilityTests: XCTestCase {
    func testLegacyHostBootstrapAndPollingWake() {
        var dsp = DSP56K()
        dsp.launch(chipMode: 1)
        XCTAssertNil(dsp.executionFault)
        XCTAssertFalse(dsp.isRunning)
        XCTAssertEqual(dsp.chipMode, 1)
        XCTAssertEqual(dsp.registerBank[DSP56K.omr] & 0x13, 1)
        let program: [UInt32] = [0x0AA980, 0, 0x54F000, 0xFFEB, 0x200032,
                                 0x0AA981, 5, 0x547000, 0xFFEB, 0x0C0000]
        for word in program {
            for register in 5...7 {
                dsp.writeHI(UInt8(truncatingIfNeeded: word >> (8 * (7 - register))), register: register)
            }
        }
        dsp.writeHI(8, register: 0)
        dsp.writeHI(0, register: 0)
        XCTAssertTrue(dsp.isRunning)
        dsp.tick(clocks: 100)
        XCTAssertTrue(dsp.parked)
        dsp.writeHI(0, register: 5)
        dsp.writeHI(0, register: 6)
        dsp.writeHI(0x21, register: 7)
        XCTAssertFalse(dsp.parked)
        dsp.tick(clocks: 100)
        XCTAssertNil(dsp.executionFault)
        XCTAssertEqual((5...7).map { dsp.readHI($0) }, [0, 0, 0x42])
        dsp.powerOnReset()
        dsp.launchNative(chipMode: 1)
        XCTAssertNotNil(dsp.executionFault)
    }

    /// The order used by DSP programs on the NeXTSTEP 3.3 disk: TXD as a GPIO output, high,
    /// then pulsed low to interrupt the CPU.
    func testTXDPulseFromGuestInstructionSequence() {
        var dsp = DSP56K()
        dsp.launch(chipMode: 0)
        let program: [UInt32] = [0x0AA101, 0x0AA321, 0x0AA521, 0x0AA501, 0x0AA521]
        for (n, word) in program.enumerated() { dsp.writeWord(2, UInt32(n), word) }
        for _ in 0..<3 { dsp.executeInstruction() }
        XCTAssertFalse(dsp.transmitInterrupt)
        dsp.executeInstruction()
        XCTAssertTrue(dsp.transmitInterrupt)
        dsp.executeInstruction()
        XCTAssertFalse(dsp.transmitInterrupt)
        XCTAssertNil(dsp.executionFault)
    }

    func testTXDRecomputesForEveryPortRegisterAndReset() {
        for legacy in [false, true] {
            var dsp = DSP56K()
            if legacy { dsp.launch(chipMode: 0) } else { dsp.launchNative(chipMode: 0) }
            let gpio: UInt32 = 0 // DSP56000/DSP56001 UM §11.1: PCC bit clear is general-purpose I/O.
            dsp.writeWord(0, 0xFFE1, gpio)
            XCTAssertFalse(dsp.transmitInterrupt)
            dsp.writeWord(0, 0xFFE3, 2)
            XCTAssertTrue(dsp.transmitInterrupt)
            dsp.writeWord(0, 0xFFE5, 2)
            XCTAssertFalse(dsp.transmitInterrupt)
            dsp.writeWord(0, 0xFFE5, 0)
            XCTAssertTrue(dsp.transmitInterrupt)
            dsp.writeWord(0, 0xFFE1, gpio ^ 2)
            XCTAssertFalse(dsp.transmitInterrupt)
            dsp.writeWord(0, 0xFFE1, gpio)
            XCTAssertTrue(dsp.transmitInterrupt)
            dsp.writeWord(0, 0xFFE3, 0)
            XCTAssertFalse(dsp.transmitInterrupt)
            dsp.writeWord(0, 0xFFE3, 2)
            dsp.powerOnReset()
            XCTAssertFalse(dsp.transmitInterrupt)
        }
    }

    func testLegacyRAMImagesAndNativeIsolation() {
        var dsp = DSP56K()
        dsp.memoryEnabled = true
        dsp.launch(chipMode: 0)
        dsp.writeWord(0, 0x2345, 0x123456)
        dsp.writeWord(0, 0x3FFF, 0xABCDEF)
        XCTAssertEqual(dsp.readWord(0, 0xAFFF), 0xABCDEF)
        XCTAssertEqual(dsp.readWord(1, 0xA345), 0x123456)
        XCTAssertEqual(dsp.programWord(0xA345), 0x123456)
        dsp.writeWord(0, 0xA345, 0x654321)
        XCTAssertEqual(dsp.readWord(2, 0x3345), 0x654321)
        XCTAssertEqual(dsp.readWord(1, 0xA345), 0x123456)
        dsp.launchNative(chipMode: 0)
        XCTAssertEqual(dsp.readWord(0, 0xA345), 0x123456)
        XCTAssertEqual(dsp.readWord(1, 0xA345), 0x123456)
        dsp.launch(chipMode: 0)
        XCTAssertEqual(dsp.readWord(0, 0xA345), 0x654321)
    }

    func testNativeModeOnABoardWithSeparateXAndYBanks() {
        var dsp = DSP56K()
        dsp.memoryEnabled = true
        dsp.launchNative(chipMode: 0, splitsExternalXY: true)
        dsp.writeWord(0, 0xA345, 0x123456)
        dsp.writeWord(1, 0xA345, 0x654321)
        XCTAssertEqual(dsp.readWord(0, 0xA345), 0x123456)
        XCTAssertEqual(dsp.readWord(1, 0xA345), 0x654321)
        XCTAssertEqual(dsp.readWord(2, 0x3345), 0x123456)
        dsp.writeRegister(DSP56K.omr, 4)
        XCTAssertEqual(dsp.readWord(0, 0x101), DSP56K.arctangentROM[1])
        dsp.launchNative(chipMode: 0)
        XCTAssertEqual(dsp.readWord(0, 0xA345), dsp.readWord(1, 0xA345))
    }

    func testCustomExternalRAMAndValueSemantics() {
        for size in [1, 8192, 32768] {
            var dsp = DSP56K(externalWords: size)
            dsp.memoryEnabled = true
            dsp.launch(chipMode: 0)
            dsp.writeWord(1, 0xA345, 0x123456)
            let lower = size == 1 ? 0x2000 : 0x2345
            XCTAssertEqual(dsp.readWord(2, UInt32(lower)), 0x123456)
            var copy = dsp
            copy.writeWord(1, 0xA345, 0x654321)
            XCTAssertEqual(dsp.readWord(1, 0xA345), 0x123456)
            XCTAssertEqual(copy.readWord(1, 0xA345), 0x654321)
        }
    }

    private func send(_ word: UInt32, to dsp: inout DSP56K) {
        for register in 5...7 { dsp.writeHI(UInt8(truncatingIfNeeded: word >> (8 * (7 - register))), register: register) }
    }

    func testLegacyHostBootstrapStartsAfter512WordsWithoutHF0() {
        var dsp = DSP56K()
        dsp.memoryEnabled = true
        dsp.launch(chipMode: 1)
        for n in 0..<511 { send(UInt32(n), to: &dsp) }
        XCTAssertFalse(dsp.isRunning)
        send(511, to: &dsp)
        XCTAssertTrue(dsp.isRunning)
        XCTAssertEqual(dsp.registerBank[DSP56K.r0], 512)
        XCTAssertEqual(dsp.programWord(511), 511)
        // The next word is data for the running program, not more program.
        send(0x123456, to: &dsp)
        XCTAssertEqual(dsp.programWord(512), 0)
        XCTAssertEqual(dsp.readWord(DSP56K.xMemory, 0xFFEB), 0x123456)
    }

    func testLegacyProgramMemoryAbove512WordsIsSharedExternalRAM() {
        var dsp = DSP56K()
        dsp.memoryEnabled = true
        dsp.launch(chipMode: 0)
        for address: UInt32 in [0x200, 0x400, 0x11FF] {
            dsp.writeWord(DSP56K.xMemory, address, 0xABC000 + address)
            XCTAssertEqual(dsp.readWord(DSP56K.pMemory, address), 0xABC000 + address)
            XCTAssertEqual(dsp.programWord(Int(address)), 0xABC000 + address)
            dsp.writeWord(DSP56K.pMemory, address, address)
            XCTAssertEqual(dsp.readWord(DSP56K.yMemory, address), address)
        }
        dsp.writeWord(DSP56K.pMemory, 0x1FF, 0x111111)
        XCTAssertEqual(dsp.readWord(DSP56K.xMemory, 0x1FF), 0)
        XCTAssertEqual(dsp.programWord(0x1FF), 0x111111)
        // Instructions are fetched from it too: MOVE #$40,X0 at P:$400.
        dsp.writeWord(DSP56K.xMemory, 0x400, 0x244000)
        dsp.writeWord(DSP56K.pMemory, 0, 0x0C0400) // JMP $400
        dsp.executeInstruction()
        dsp.executeInstruction()
        XCTAssertNil(dsp.executionFault)
        XCTAssertEqual(dsp.registerBank[DSP56K.x0], 0x400000)
        dsp.launchNative(chipMode: 0)
        XCTAssertEqual(dsp.programWord(0x400), 0)
    }
}
