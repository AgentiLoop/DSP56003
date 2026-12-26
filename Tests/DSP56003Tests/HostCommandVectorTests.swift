import XCTest
import DSP56003

final class HostCommandVectorTests: XCTestCase {
    func testTwoWordHostCommandDoesNotExecuteItsExtension() {
        var dsp = DSP56K()
        dsp.writeWord(DSP56K.pMemory, 0, 0x0C0040)
        dsp.writeWord(DSP56K.pMemory, 0x24, 0x0A7020) // BSET #0,X:>$FF
        dsp.writeWord(DSP56K.pMemory, 0x25, 0x0000FF)
        dsp.writeWord(DSP56K.pMemory, 0x40, 0)
        dsp.launch(chipMode: 0)
        dsp.writeRegister(DSP56K.sr, 0)
        dsp.writeWord(DSP56K.xMemory, 0xFFFF, 0xB400)
        dsp.writeWord(DSP56K.xMemory, 0xFFE8, 4)
        dsp.executeInstruction()
        dsp.writeHI(0x92, register: 1)
        dsp.executeInstruction()
        XCTAssertNil(dsp.executionFault)
        XCTAssertEqual(dsp.programCounter, 0x40)
        XCTAssertEqual(dsp.readWord(DSP56K.xMemory, 0xFF), 1)
        dsp.executeInstruction()
        XCTAssertNil(dsp.executionFault)
        XCTAssertEqual(dsp.programCounter, 0x41)
    }

    func testTwoWordJSRInHostVectorReturnsToInterruptedProgram() {
        var dsp = DSP56K()
        dsp.writeWord(DSP56K.pMemory, 0, 0x0C0040)
        dsp.writeWord(DSP56K.pMemory, 0x24, 0x0BF080)
        dsp.writeWord(DSP56K.pMemory, 0x25, 0x60)
        dsp.writeWord(DSP56K.pMemory, 0x60, 4)
        dsp.launch(chipMode: 0)
        dsp.writeRegister(DSP56K.sr, 0)
        dsp.writeWord(DSP56K.xMemory, 0xFFFF, 0xB400)
        dsp.writeWord(DSP56K.xMemory, 0xFFE8, 4)
        dsp.executeInstruction()
        dsp.writeHI(0x92, register: 1)
        dsp.executeInstruction()
        XCTAssertNil(dsp.executionFault)
        XCTAssertEqual(dsp.programCounter, 0x60)
        dsp.executeInstruction()
        XCTAssertNil(dsp.executionFault)
        XCTAssertEqual(dsp.programCounter, 0x40)
        XCTAssertEqual(dsp.registerBank[DSP56K.sp], 0)
    }
}
