import XCTest
import DSP56003

final class LoopCallTests: XCTestCase {
    func testCallTargetAfterLoopEndDoesNotFinishIteration() {
        var dsp = DSP56K()
        // DO #2,$5; JSR >$6; NOP; NOP; RTS
        let program: [UInt32] = [0x060280, 5, 0x0BF080, 6, 0, 0, 0x0C]
        for (address, word) in program.enumerated() {
            dsp.writeWord(DSP56K.pMemory, UInt32(address), word)
        }
        dsp.launch(chipMode: 0)
        dsp.executeInstruction()
        dsp.executeInstruction()
        XCTAssertNil(dsp.executionFault)
        XCTAssertEqual(dsp.programCounter, 6)
        XCTAssertEqual(dsp.registerBank[DSP56K.lc], 2)
        dsp.executeInstruction()
        XCTAssertEqual(dsp.programCounter, 4)
        dsp.executeInstruction()
        dsp.executeInstruction()
        XCTAssertEqual(dsp.programCounter, 2)
        XCTAssertEqual(dsp.registerBank[DSP56K.lc], 1)
        dsp.executeInstruction()
        dsp.executeInstruction()
        dsp.executeInstruction()
        dsp.executeInstruction()
        XCTAssertEqual(dsp.programCounter, 6)
        XCTAssertEqual(dsp.registerBank[DSP56K.sp], 0)
        XCTAssertEqual(dsp.registerBank[DSP56K.sr] & DSP56K.loopFlag, 0)
    }
}
