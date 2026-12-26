import Foundation

// Replay captured board/DSP56003 API calls without the guest CPU or disk in the timed region.
// Binary records are little-endian UInt64: kind in bits 56...63, register/address
// in bits 32...47, argument or expected read byte in bits 0...31.
let arguments = CommandLine.arguments
precondition(arguments.count >= 2, "usage: replay trace.bin [repetitions] [interpreter]")
let data = try Data(contentsOf: URL(fileURLWithPath: arguments[1]))
precondition(data.count % 8 == 0)
let events = data.withUnsafeBytes { bytes in
    stride(from: 0, to: bytes.count, by: 8).map { UInt64(littleEndian: bytes.loadUnaligned(fromByteOffset: $0, as: UInt64.self)) }
}
let repetitions = arguments.count > 2 ? Int(arguments[2])! : 7
precondition(repetitions > 0, "repetitions must be positive")
let interpreter = arguments.contains("interpreter")
var measurements: [Double] = []
for iteration in 0...repetitions {
    var dsp = DSP56K(externalWords: 8192)
    dsp.scoreEnabled = !interpreter
    dsp.phraseCompilerEnabled = !interpreter
    var mismatches = 0, reads = 0, firstMismatch: Int? = nil
    var mismatchesByRegister = [Int](repeating: 0, count: 8)
    var firstMismatchDetail: String? = nil
    var checksum: UInt64 = 0
    let begin = DispatchTime.now().uptimeNanoseconds
    for (index, event) in events.enumerated() {
        let argument = UInt32(truncatingIfNeeded: event)
        let register = Int((event >> 32) & 0xFFFF)
        switch event >> 56 {
        case 1: dsp.tick(clocks: Int(argument))
        case 2:
            let value = dsp.readHI(register)
            reads += 1
            checksum = checksum &* 16777619 ^ UInt64(value)
            if value != UInt8(truncatingIfNeeded: argument) {
                mismatches += 1
                mismatchesByRegister[register & 7] += 1
                if firstMismatch == nil {
                    firstMismatch = index
                    firstMismatchDetail = "event=\(index) register=\(register & 7) expected=0x\(String(UInt8(truncatingIfNeeded: argument), radix: 16)) actual=0x\(String(value, radix: 16)) pc=0x\(String(dsp.programCounter, radix: 16))"
                }
            }
        case 3: dsp.writeHI(UInt8(truncatingIfNeeded: argument), register: register)
        case 4: dsp.powerOnReset()
        case 5: dsp.launch(chipMode: argument)
        case 6: dsp.memoryEnabled = argument != 0
        case 7: dsp.writeWord(DSP56K.pMemory, UInt32(register), argument)
        default: fatalError("Unknown replay event")
        }
        precondition(dsp.executionFault == nil, "Processor fault at event \(index): \(dsp.executionFault ?? "")")
    }
    let seconds = Double(DispatchTime.now().uptimeNanoseconds - begin) / 1e9
    if iteration > 0 { measurements.append(seconds) }
    print("run=\(iteration) seconds=\(seconds) events=\(events.count) reads=\(reads) mismatches=\(mismatches) first=\(firstMismatch.map(String.init) ?? "none") checksum=\(checksum) compiled=\(dsp.compiledWords)")
    if let firstMismatchDetail {
        let counts = mismatchesByRegister.enumerated().filter { $0.element > 0 }.map { "r\($0.offset)=\($0.element)" }.joined(separator: " ")
        let diagnostic = "Replay diverged: \(firstMismatchDetail)\nMismatch counts: \(counts)\n"
        FileHandle.standardError.write(Data(diagnostic.utf8))
    }
    precondition(mismatches == 0, "Replay diverged; timing is not an equivalent workload")
}
let sorted = measurements.sorted()
print("median_seconds=\(sorted[sorted.count / 2]) min_seconds=\(sorted.first!) max_seconds=\(sorted.last!) interpreter=\(interpreter)")
