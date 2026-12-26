import XCTest
@testable import DSP56003

final class NativeLoopTests: XCTestCase {
    private func machine(_ word: UInt32, repeating: Bool = false, ring: UInt32 = 31) -> DSP56K {
        var dsp = DSP56K()
        dsp.launchNative(chipMode: 0)
        let program: [UInt32] = repeating ? [0x0641A0, word, 0x0C0002] : [0x064180, 2, word, 0x0C0003]
        for (i, word) in program.enumerated() { dsp.writeWord(2, UInt32(i), word) }
        let xn = Int((word >> 8) & 7), yn = Int((word >> 13) & 3) | ((xn ^ 4) & 4)
        dsp.writeRegister(DSP56K.m0 + xn, ring)
        dsp.writeRegister(DSP56K.m0 + yn, ring)
        dsp.writeRegister(DSP56K.r0 + xn, 63)
        dsp.writeRegister(DSP56K.r0 + yn, 95)
        for i: UInt32 in 0..<256 {
            dsp.writeWord(0, i, i & 1 == 0 ? 0x800000 + i : 0x7FFFFF - i)
            dsp.writeWord(1, i, i & 2 == 0 ? 0x800010 + i : 0x700000 - i)
        }
        for r in DSP56K.x0...DSP56K.y1 { dsp.writeRegister(r, 0x800000 + UInt32(r)) }
        dsp.writeRegister(DSP56K.a2, 0x7F)
        dsp.writeRegister(DSP56K.a1, 0xFFFFFE)
        dsp.writeRegister(DSP56K.b2, 0x80)
        dsp.writeRegister(DSP56K.b1, 1)
        return dsp
    }

    private func compare(_ fast: DSP56K, _ slow: DSP56K, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(fast.executionFault, slow.executionFault, file: file, line: line)
        XCTAssertEqual(fast.registerBank, slow.registerBank, file: file, line: line)
        XCTAssertEqual(fast.programCounter, slow.programCounter, file: file, line: line)
        XCTAssertEqual(fast.instructionCycles, slow.instructionCycles, file: file, line: line)
        XCTAssertEqual(fast.isRunning, slow.isRunning, file: file, line: line)
    }

    func testNativeLoopsMatchAtEveryClockBoundary() {
        #if arch(arm64)
        let pairs = [(4,4), (6,6), (5,4), (7,6), (4,7), (6,4), (5,6), (7,5)]
        for group in 0..<8 {
            for xr in 0..<2 {
                for yr in 0..<2 where [4 + xr, 6 + yr].contains(pairs[group].0) && [4 + xr, 6 + yr].contains(pairs[group].1) {
                    for low: UInt32 in [0x82, 0x86, 0x8A, 0x8E] {
                        let word = UInt32(0xF09800 | (xr << 18) | (yr << 16) | (group << 4)) | low
                        for repeating in [false, true] {
                            var fast = machine(word, repeating: repeating), slow = fast
                            slow.phraseCompilerEnabled = false
                            for clocks in [1, 2, 3, 7, 11, 29, 31, 60, 1, 2, 9] {
                                fast.tick(clocks: clocks)
                                slow.tick(clocks: clocks)
                                compare(fast, slow)
                            }
                            XCTAssertGreaterThan(fast.compiledWords, 0)
                            XCTAssertEqual(slow.compiledWords, 0)
                        }
                    }
                }
            }
        }
        #endif
    }

    func testNativeFallbackAndSwitches() {
        for mode in 0..<5 {
            var fast = machine(0xF098D2, ring: mode == 0 ? 30 : 31)
            if mode == 1 { fast.scoreEnabled = false }
            if mode == 2 { fast.phraseCompilerEnabled = false }
            if mode == 3 { fast.writeWord(0, 0xFFE8, 1) }
            if mode == 4 { fast.writeRegister(DSP56K.r0, 0x100) }
            var slow = fast
            slow.scoreEnabled = false
            fast.tick(clocks: 200)
            slow.tick(clocks: 200)
            compare(fast, slow)
            XCTAssertEqual(fast.compiledWords, 0)
        }
    }

    func testRewrittenProgramAndPendingInterruptDoNotUseStaleCode() {
        var fast = machine(0xF098D2), slow = fast
        slow.scoreEnabled = false
        fast.tick(clocks: 35); slow.tick(clocks: 35)
        fast.writeWord(2, 2, 0xF098DE); slow.writeWord(2, 2, 0xF098DE)
        fast.tick(clocks: 13); slow.tick(clocks: 13)
        compare(fast, slow)
        let count = fast.compiledWords
        fast.latchInterrupt(DSP56K.vecNonMaskable, true)
        slow.latchInterrupt(DSP56K.vecNonMaskable, true)
        fast.tick(clocks: 1); slow.tick(clocks: 1)
        compare(fast, slow)
        XCTAssertEqual(fast.compiledWords, count)
    }
}
