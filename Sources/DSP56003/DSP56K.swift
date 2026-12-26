// Independent DSP56003 interpreter. Hardware references: DSP56003/005 UM §§3,5,
// Appendix A; DSP56000 Family Manual §§3–7 and Appendix A.
public struct DSP56K {
    public static let x0 = 4, x1 = 5, y0 = 6, y1 = 7
    public static let a0 = 8, b0 = 9, a2 = 10, b2 = 11, a1 = 12, b1 = 13, a = 14, b = 15
    public static let r0 = 16, n0 = 24, m0 = 32
    public static let sr = 57, omr = 58, sp = 59, ssh = 60, ssl = 61, la = 62, lc = 63
    public static let carryFlag: UInt32 = 1, overflowFlag: UInt32 = 2, zeroFlag: UInt32 = 4, negativeFlag: UInt32 = 8
    public static let unnormalizedFlag: UInt32 = 16, extensionFlag: UInt32 = 32, limitFlag: UInt32 = 64
    public static let interruptMask0: UInt32 = 0x100, interruptMask1: UInt32 = 0x200
    public static let scaling0: UInt32 = 0x400, scaling1: UInt32 = 0x800, traceEnable: UInt32 = 0x2000, loopFlag: UInt32 = 0x8000
    public static let xMemory = 0, yMemory = 1, pMemory = 2
    public static let portBControl = 0x20, portCControl = 0x21, portBDirection = 0x22, portCDirection = 0x23
    public static let portBData = 0x24, portCData = 0x25, hostControl = 0x28, hostStatus = 0x29, hostData = 0x2B
    public static let ssiControlA = 0x2C, ssiControlB = 0x2D, ssiStatus = 0x2E, ssiData = 0x2F
    public static let sciControl = 0x30, sciStatus = 0x31, sciClockControl = 0x32, busControl = 0x3E, interruptPriority = 0x3F
    public static let vecReset = 0, vecStackFault = 1, vecTraced = 2, vecSoftwareInterrupt = 3, vecLineA = 4, vecLineB = 5
    public static let vecSSIReceive = 6, vecSSIReceiveE = 7, vecSSITransmit = 8, vecSSITransmitE = 9
    public static let vecSCIReceive = 10, vecSCIReceiveE = 11, vecSCITransmit = 12, vecSCIIdle = 13, vecSCITimerTick = 14
    public static let vecNonMaskable = 15, vecHostReceive = 16, vecHostTransmit = 17, vecHostVectored = 18, vecBadOpcode = 31
    public static let vecLineC = 22, vecLineD = 23, vecTimer = 30
    public static let programRAMWords = 4608
    /// DSP56001 internal program RAM and host bootstrap length, used after `launch(chipMode:)`.
    public static let compatibilityProgramRAMWords = 512
    public static let arctangentROM = DataROM.arctangent
    /// DSP56001 compatibility table; native DSP56003 X ROM uses arctangentROM.
    public static let compandingROM = DataROM.companding
    public static let sineROM = DataROM.sine

    public struct Value56: Equatable, Sendable {
        var bits: UInt64 = 0
    }



    public let externalWords: Int
    public internal(set) var isRunning = false
    public internal(set) var programCounter: UInt32 = 0
    public internal(set) var registerBank = RegisterBank()
    public internal(set) var chipMode: UInt32 = 0
    public internal(set) var instructionCycles = 2
    public internal(set) var hostMode = 0
    public internal(set) var requestEnables: UInt8 = 0
    public var dmaBytesLeft = 0
    public internal(set) var hostRequest = false
    public internal(set) var transmitInterrupt = false
    public private(set) var parked = false
    public internal(set) var waitingForInterrupt = false
    public internal(set) var stopped = false
    /// Instruction-level halt; the serial OnCE command interface is not modeled.
    public private(set) var debugHalted = false
    /// Optional native execution of supported loop bodies; other instructions use the interpreter.
    public var scoreEnabled = true
    public var phraseCompilerEnabled = true
    public private(set) var compiledWords = 0
    public var hostInterruptPending: Bool { hostRequest && hostMode == 0 }
    public var dmaPending: Bool { hostRequest && hostMode != 0 }
    public var dmaPendingInPlace: Bool { mutating get { hostRequest && hostMode != 0 } }
    public var memoryEnabled: Bool {
        get { externalRAM != nil }
        set { externalRAM = newValue ? [UInt32](repeating: 0, count: externalWords) : nil }
    }
    /// Unsupported behavior stops execution instead of silently executing a NOP.
    public private(set) var executionFault: String?
    public private(set) var faultAddress: UInt32?
    public private(set) var faultInstruction: UInt32?

    private var programRAM = [UInt32](repeating: 0, count: programRAMWords)
    private var dataRAM = [[UInt32]](repeating: [UInt32](repeating: 0, count: 256), count: 2)
    private var externalRAM: [UInt32]?
    private var peripherals = [UInt32](repeating: 0, count: 64)
    private var stack = [(UInt32, UInt32)](repeating: (0, 0), count: 16)
    private var clocksLeft = 0
    private var bootstrapPosition = 0
    private var interruptRequests: UInt64 = 0
    private var irqA = false
    private var vectorWords = 0
    private var vectorAddress: UInt32 = 0
    private var interruptedPC: UInt32 = 0
    /// SR interrupt mask a JSR in the current vector sets: the interrupt's own level and below.
    private var vectorMask: UInt32 = 0x300
    private var opcode: UInt32 = 0
    private var origin: UInt32 = 0
    private var instructionEnd: UInt32 = 0
    private var loopPassFinished = false
    private var repeatCount = 0
    private var repeatPC: UInt32 = 0
    private var repeatSavedLC: UInt32 = 0
    private var repeatOpcode: UInt32?
    private var icr: UInt8 = 0
    private var cvr: UInt8 = 0x12
    private var ivr: UInt8 = 0x0F
    private var hostTX: UInt32 = 0
    private var hostRX: UInt32 = 0
    private var dspRX: UInt32 = 0
    private var dspTX: UInt32 = 0
    private var hostTXFull = false
    private var hostRXFull = false
    private var dspRXFull = false
    private var dspTXFull = false
    private var legacyBoard = false
    /// Board wiring: X and Y have separate halves of the external RAM while A15 is high.
    private var splitsExternalXY = false
    /// Program addresses below this are internal; the rest are external.
    private var internalProgramWords = programRAMWords
    private var dmaRegister = 5
    private var pendingAddressMask: UInt32 = 0
    private var activeAddressMask: UInt32 = 0
    private var pendingAddressValues = RegisterBank()
    private var activeAddressValues = RegisterBank()
    private var pendingMultiplyMode: Bool?
    private var activeMultiplyMode: Bool?

    public init(externalWords: Int = 8192) {
        precondition(externalWords > 0, "External RAM must contain at least one word")
        self.externalWords = externalWords
        powerOnReset()
    }

    public mutating func powerOnReset() {
        isRunning = false
        waitingForInterrupt = false
        stopped = false
        debugHalted = false
        parked = false
        irqA = false
        programCounter = 0
        chipMode = 0
        clocksLeft = 0
        instructionCycles = 2
        bootstrapPosition = 0
        repeatCount = 0
        repeatOpcode = nil
        interruptRequests = 0
        pendingAddressMask = 0; activeAddressMask = 0
        pendingMultiplyMode = nil; activeMultiplyMode = nil
        vectorWords = 0
        executionFault = nil
        faultAddress = nil
        faultInstruction = nil
        for n in 0..<8 { registerBank[Self.m0 + n] = 0xFFFF }
        for r in [Self.sp, Self.ssh, Self.ssl, Self.omr] { registerBank[r] = 0 }
        registerBank[Self.sr] = 0x300
        resetPeripherals()
    }

    private mutating func resetPeripherals() {
        peripherals = [UInt32](repeating: 0, count: 64)
        peripherals[Self.busControl] = 0xFFFF
        peripherals[Self.ssiStatus] = 0x40
        peripherals[Self.sciStatus] = 3
        ivr = 0x0F
        resetHost()
        transmitInterrupt = false
    }

    /// What every reset clears, STOP included; IVR and HCR survive STOP (DSP56000/DSP56001 UM Tables 8-7, 8-8).
    private mutating func resetHost() {
        icr = 0; cvr = 0x12
        hostTXFull = false; hostRXFull = false; dspRXFull = false; dspTXFull = false
        hostMode = 0; requestEnables = 0; hostRequest = false
        dmaBytesLeft = 0; dmaRegister = 5
    }

/// Existing DSP56001 clients use mode 1 for host bootstrap.
    public mutating func launch(chipMode requested: UInt32) {
        launchNative(chipMode: requested == 1 ? 4 : requested)
        legacyBoard = true
        splitsExternalXY = true
        internalProgramWords = Self.compatibilityProgramRAMWords
        if requested == 1 && executionFault == nil {
            chipMode = isRunning ? 2 : 1 // HF0 already set ends the bootstrap at once.
            registerBank[Self.omr] = (registerBank[Self.omr] & ~0x13) | chipMode
        }
    }

    /// Three-pin DSP56003 operating modes, without the legacy mode-1 alias. `splitsExternalXY` puts
    /// the chip on a board wired like the NeXT's (see `externalIndex`).
    public mutating func launchNative(chipMode requested: UInt32, splitsExternalXY: Bool = false) {
        legacyBoard = false
        self.splitsExternalXY = splitsExternalXY
        internalProgramWords = Self.programRAMWords
        executionFault = nil; faultAddress = nil; faultInstruction = nil
        chipMode = requested & 7
        registerBank[Self.omr] = (registerBank[Self.omr] & ~0x13) | (chipMode & 3) | ((chipMode & 4) << 2)
        programCounter = chipMode == 2 ? 0xE000 : 0
        clocksLeft = 0; repeatCount = 0; repeatOpcode = nil; vectorWords = 0
        pendingAddressMask = 0; activeAddressMask = 0
        pendingMultiplyMode = nil; activeMultiplyMode = nil
        waitingForInterrupt = false; stopped = false; parked = false
        debugHalted = false
        bootstrapPosition = 0
        isRunning = true
        switch chipMode {
        case 1, 7:
            let start = chipMode == 1 ? 0xC000 : 0x8000
            guard externalRAM != nil else { fail("EPROM bootstrap requires external memory"); return }
            for n in 0..<Self.programRAMWords {
                var word: UInt32 = 0
                for byte in 0..<3 {
                    word |= (externalRAM![(start + 3 * n + byte) % externalWords] & 255) << (8 * byte)
                }
                programRAM[n] = word
            }
            bootstrapPosition = Self.programRAMWords
            finishBootstrap()
        case 4, 5:
            isRunning = false
            peripherals[Self.portBControl] = 1
            registerBank[Self.r0] = 0
            if icr & 8 != 0 { finishBootstrap() }
        case 6:
            fail("SCI bootstrap is not implemented")
        default: break
        }
    }

    private mutating func finishBootstrap() {
        // DSP56000/DSP56001 UM §3.3.5.2: the DSP56001 bootstrap program ends by entering mode 2.
        chipMode = legacyBoard && chipMode == 1 ? 2 : 0
        registerBank[Self.omr] = (registerBank[Self.omr] & ~0x13) | chipMode
        registerBank[Self.sr] &= ~0xFF
        registerBank[Self.r0] = UInt32(bootstrapPosition)
        registerBank[Self.r0 + 1] = 0
        programCounter = 0
        isRunning = true
    }

    public mutating func readWord(_ space: Int, _ address: UInt32) -> UInt32 {
        precondition((0...2).contains(space))
        let index = Int(address & 0xFFFF)
        let mode = registerBank[Self.omr]
        if space == Self.pMemory {
            if mode & 3 != 3 && index < internalProgramWords { return programRAM[index] }
        } else {
            if space == Self.xMemory && index >= 0xFFC0 { return readPeripheral(index - 0xFFC0) }
            if space == Self.xMemory || mode & 8 == 0 {
                if index < 256 { return dataRAM[space][index] }
                if index < 512 && mode & 4 != 0 {
                    if space == Self.yMemory { return Self.sineROM[index - 256] }
                    return legacyBoard ? Self.compandingROM[index - 256] : Self.arctangentROM[index - 256]
                }
            }
        }
        return externalRAM?[externalIndex(space, index)] ?? 0
    }

    /// NeXT board wiring, not a DSP feature. NeXT Developer documentation, "Details of the DSP",
    /// Memory Map: image 1 is one memory for all spaces; image 2 (A15 high) has separate X and Y banks.
    private func externalIndex(_ space: Int, _ address: Int) -> Int {
        if splitsExternalXY && space != Self.pMemory && address & 0x8000 != 0 && externalWords >= 2 {
            let half = externalWords / 2
            return address % half + (space == Self.xMemory ? half : 0)
        }
        return address % externalWords
    }

    public mutating func writeWord(_ space: Int, _ address: UInt32, _ word: UInt32) {
        precondition((0...2).contains(space))
        let index = Int(address & 0xFFFF), value = word & 0xFFFFFF
        let mode = registerBank[Self.omr]
        if space == Self.pMemory {
            if mode & 3 != 3 && index < internalProgramWords { programRAM[index] = value; return }
        } else {
            if space == Self.xMemory && index >= 0xFFC0 { writePeripheral(index - 0xFFC0, value); return }
            if space == Self.xMemory || mode & 8 == 0 {
                if index < 256 { dataRAM[space][index] = value; return }
                if index < 512 && mode & 4 != 0 { return }
            }
        }
        if externalRAM != nil { externalRAM![externalIndex(space, index)] = value }
    }

    public func programWord(_ address: Int) -> UInt32 {
        let index = address & 0xFFFF
        if registerBank[Self.omr] & 3 != 3 && index < internalProgramWords { return programRAM[index] }
        return externalRAM?[index % externalWords] ?? 0
    }

    public mutating func writeRegister(_ code: Int, _ value: UInt32) {
        let r = code & 63
        switch r {
        case Self.a, Self.b: putAccumulator(r - Self.a, Self.signed24(value) << 24)
        case Self.a2, Self.b2: registerBank[r] = value & 255
        case Self.r0..<Self.m0 + 8, Self.la, Self.lc: registerBank[r] = value & 0xFFFF
        case Self.sr:
            registerBank[r] = value & 0xEFFF
            if activeMultiplyMode == nil { pendingMultiplyMode = nil }
        case Self.omr:
            registerBank[r] = value & 0x5F
            chipMode = (value & 3) | ((value >> 2) & 4)
        case Self.sp:
            registerBank[r] = value & 63
            refreshStack()
        case Self.ssh: push(value, registerBank[Self.ssl])
        case Self.ssl:
            stack[Int(registerBank[Self.sp] & 15)].1 = value & 0xFFFF
            refreshStack()
        default: registerBank[r] = value & 0xFFFFFF
        }
    }

    private mutating func writeMoveRegister(_ code: Int, _ value: UInt32) {
        let r = code & 63
        if (Self.r0..<Self.m0 + 8).contains(r) {
            pendingAddressValues[r] = registerBank[r]
            pendingAddressMask |= UInt32(1) << (r - Self.r0)
        }
        writeRegister(r, value)
    }

    private func addressRegister(_ r: Int) -> UInt32 {
        activeAddressMask & (UInt32(1) << (r - Self.r0)) == 0 ? registerBank[r] : activeAddressValues[r]
    }

    private mutating func registerValue(_ code: Int) -> UInt32 {
        let r = code & 63
        if r == Self.a || r == Self.b {
            var value = accumulator(r - Self.a)
            switch (registerBank[Self.sr] >> 10) & 3 {
            case 1: value >>= 1
            case 2: value <<= 1
            default: break
            }
            let high = value >> 24
            if high > 0x7FFFFF { registerBank[Self.sr] |= Self.limitFlag; return 0x7FFFFF }
            if high < -0x800000 { registerBank[Self.sr] |= Self.limitFlag; return 0x800000 }
            return UInt32(truncatingIfNeeded: high) & 0xFFFFFF
        }
        if r == Self.ssh { return pop().0 }
        if r == Self.a2 || r == Self.b2 {
            return UInt32(truncatingIfNeeded: Int32(Int8(bitPattern: UInt8(registerBank[r] & 255)))) & 0xFFFFFF
        }
        return registerBank[r]
    }

    private mutating func refreshStack() {
        let top = stack[Int(registerBank[Self.sp] & 15)]
        registerBank[Self.ssh] = top.0
        registerBank[Self.ssl] = top.1
    }

    private mutating func push(_ high: UInt32, _ low: UInt32) {
        let sp = registerBank[Self.sp]
        let next = (sp + 1) & 15
        registerBank[Self.sp] = (sp & 0x30) | next
        if next == 0 {
            registerBank[Self.sp] |= 0x10
            latchInterrupt(Self.vecStackFault, true)
        } else { stack[Int(next)] = (high & 0xFFFF, low & 0xFFFF) }
        refreshStack()
    }

    private mutating func pop() -> (UInt32, UInt32) {
        let sp = registerBank[Self.sp], index = Int(sp & 15)
        let result = stack[index]
        registerBank[Self.sp] = (sp & 0x30) | ((sp &- 1) & 15)
        if index == 0 {
            registerBank[Self.sp] |= 0x30
            latchInterrupt(Self.vecStackFault, true)
        }
        refreshStack()
        return result
    }

    private mutating func readPeripheral(_ offset: Int) -> UInt32 {
        switch offset {
        case Self.hostStatus:
            return (dspRXFull ? 1 : 0) | (dspTXFull ? 0 : 2) | (cvr & 0x80 != 0 ? 4 : 0) | UInt32(icr & 0x18)
        case Self.hostData:
            let value = dspRX
            dspRXFull = false
            transferHostBuffers()
            return value
        default: return peripherals[offset]
        }
    }

    private mutating func writePeripheral(_ offset: Int, _ value: UInt32) {
        switch offset {
        case Self.hostStatus: return
        case Self.hostControl: peripherals[offset] = value & 31
        case Self.hostData:
            dspTX = value; dspTXFull = true
        case Self.portBControl: peripherals[offset] = value & 3
        case Self.interruptPriority: peripherals[offset] = value & 0xFFFFF
        case Self.busControl: peripherals[offset] = value & 0xFFFF
        default: peripherals[offset] = value
        }
        if offset == Self.portCControl || offset == Self.portCDirection || offset == Self.portCData {
            // DSP56000/DSP56001 UM §11.1: a clear PCC bit makes the pin general-purpose I/O and
            // PCDDR/PCD drive it; set, TXD belongs to the SCI, idle high while TE is clear (§11.2.2.1.8).
            let gpio = peripherals[Self.portCControl] & 2 == 0
            transmitInterrupt = gpio && peripherals[Self.portCDirection] & 2 != 0 && peripherals[Self.portCData] & 2 == 0
        }
        transferHostBuffers()
    }

    private mutating func transferHostBuffers() {
        if hostTXFull && !dspRXFull {
            dspRX = hostTX; dspRXFull = true; hostTXFull = false
        }
        if dspTXFull && !hostRXFull {
            hostRX = dspTX; hostRXFull = true; dspTXFull = false
        }
        hostRequest = (icr & 1 != 0 && hostRXFull) || (icr & 2 != 0 && !hostTXFull)
    }

    public mutating func readHI(_ register: Int) -> UInt8 {
        let r = register & 7
        switch r {
        case 0: return icr
        case 1: return cvr
        case 2:
            var status: UInt8 = hostRXFull ? 1 : 0
            if !hostTXFull { status |= 2 }
            if !hostTXFull && !dspRXFull { status |= 4 }
            status |= UInt8(peripherals[Self.hostControl] & 0x18)
            if hostMode != 0 { status |= 0x40 }
            if hostRequest { status |= 0x80 }
            return status
        case 3: return ivr
        case 5...7:
            let value = UInt8(truncatingIfNeeded: hostRX >> (8 * (7 - r)))
            if r == 7 && !stopped { hostRXFull = false; transferHostBuffers(); parked = false }
            return value
        default: return 0
        }
    }

    public mutating func writeHI(_ value: UInt8, register: Int) {
        guard !stopped else { return }
        parked = false
        switch register & 7 {
        case 0:
            icr = value & 0x7B
            hostMode = Int((icr >> 5) & 3)
            requestEnables = icr & 3
            if value & 0x80 != 0 {
                if icr & 1 != 0 { hostRXFull = false; dspTXFull = false }
                if icr & 2 != 0 { hostTXFull = false; dspRXFull = false }
                dmaRegister = hostMode == 0 ? 5 : hostMode + 4
            }
            if !isRunning && executionFault == nil && (chipMode == 1 || chipMode == 4 || chipMode == 5) && icr & 8 != 0 { finishBootstrap() }
        case 1: cvr = value & (legacyBoard ? 0x9F : 0xBF) // The DSP56001 has five vector bits (UM §10.2.3.3.1).
        case 3: ivr = value
        case 5...7:
            let r = register & 7, shift = 8 * (7 - r)
            hostTX = (hostTX & ~(UInt32(255) << shift)) | (UInt32(value) << shift)
            if r == 7 {
                if !isRunning && executionFault == nil && (chipMode == 1 || chipMode == 4 || chipMode == 5) {
                    programRAM[bootstrapPosition] = hostTX
                    bootstrapPosition += 1
                    registerBank[Self.r0] = UInt32(bootstrapPosition)
                    if bootstrapPosition == internalProgramWords { finishBootstrap() }
                } else { hostTXFull = true }
            }
        default: break
        }
        transferHostBuffers()
    }

    public mutating func latchInterrupt(_ number: Int, _ set: Bool) {
        guard (0..<64).contains(number) else { return }
        if number == Self.vecLineA { irqA = set }
        let mask = UInt64(1) << number
        if set { interruptRequests |= mask; parked = false } else { interruptRequests &= ~mask }
    }

    private mutating func arbitrateInterrupt() {
        guard vectorWords == 0, repeatCount == 0 else { return }
        var requests = interruptRequests
        if peripherals[Self.hostControl] & 1 != 0 && dspRXFull { requests |= 1 << Self.vecHostReceive }
        if peripherals[Self.hostControl] & 2 != 0 && !dspTXFull { requests |= 1 << Self.vecHostTransmit }
        if peripherals[Self.hostControl] & 4 != 0 && cvr & 0x80 != 0 { requests |= 1 << Self.vecHostVectored }
        guard requests != 0 else { return }
        let order = [31, 15, 1, 2, 3, 4, 5, 22, 23, 18, 16, 17, 7, 6, 9, 8, 11, 10, 12, 13, 14, 30, 29, 24, 25, 26, 27, 28]
        var winner: Int?, highest = -1
        for number in order where requests & (UInt64(1) << number) != 0 {
            let level: Int
            if [31, 15, 1, 2, 3].contains(number) { level = 3 }
            else {
                let shift: Int
                switch number {
                case 4: shift = 0
                case 5: shift = 3
                case 22: shift = 6
                case 23: shift = 8
                case 16...18: shift = 10
                case 6...9: shift = 12
                case 10...14: shift = 14
                case 30: shift = 16
                default: shift = 18
                }
                level = Int((peripherals[Self.interruptPriority] >> shift) & 3) - 1
            }
            if level > highest && (level == 3 || level >= Int((registerBank[Self.sr] >> 8) & 3)) {
                highest = level; winner = number
            }
        }
        guard let number = winner else { return }
        interruptRequests &= ~(UInt64(1) << number)
        interruptedPC = programCounter
        vectorMask = UInt32(min(highest + 1, 3)) << 8
        vectorAddress = UInt32(number * 2)
        if number == Self.vecHostVectored { vectorAddress = UInt32(cvr & 63) * 2; cvr &= 0x7F }
        vectorWords = 2
        waitingForInterrupt = false
    }

    public mutating func tick(clocks: Int) {
        guard clocks > 0, isRunning, executionFault == nil, !parked, !debugHalted else { return }
        clocksLeft += clocks
        while clocksLeft > 0 && isRunning && executionFault == nil {
            if executeNativeLoop() { continue }
            executeInstruction()
            if stopped || waitingForInterrupt || parked || debugHalted { clocksLeft = 0; break }
            clocksLeft -= instructionCycles
        }
    }

    private mutating func executeNativeLoop() -> Bool {
        guard scoreEnabled, phraseCompilerEnabled, !stopped, !waitingForInterrupt, !debugHalted,
              pendingAddressMask == 0, pendingMultiplyMode == nil,
              vectorWords == 0, interruptRequests == 0, peripherals[Self.hostControl] & 7 == 0,
              registerBank[Self.sr] & 0x6000 == 0, registerBank[Self.omr] & 8 == 0 else { return false }
        let repeating = repeatCount > 0 && programCounter == repeatPC
        let remaining: Int
        if repeating { remaining = repeatCount }
        else {
            guard repeatCount == 0, registerBank[Self.sr] & Self.loopFlag != 0,
                  programCounter == registerBank[Self.la], programCounter == registerBank[Self.ssh] else { return false }
            remaining = registerBank[Self.lc] == 0 ? 65536 : Int(registerBank[Self.lc])
        }
        // Leave the last iteration to the interpreter for REP/DO and nested-stack completion.
        let count = min(remaining - 1, clocksLeft / 2 + clocksLeft % 2)
        guard count > 0 else { return false }
        let word = repeating ? (repeatOpcode ?? programWord(Int(programCounter))) : programWord(Int(programCounter))
        guard word & 0xF09883 == 0xF09882,
              (word >> 18) & 3 < 2, (word >> 16) & 3 < 2 else { return false }
        let xn = Int((word >> 8) & 7), yn = Int((word >> 13) & 3) | ((xn ^ 4) & 4)
        let xMask = Int(registerBank[Self.m0 + xn]), yMask = Int(registerBank[Self.m0 + yn])
        let xAddress = Int(registerBank[Self.r0 + xn]), yAddress = Int(registerBank[Self.r0 + yn])
        guard xMask > 0, yMask > 0, xMask < 256, yMask < 256,
              xMask & (xMask + 1) == 0, yMask & (yMask + 1) == 0,
              xAddress < 256, yAddress < 256,
              let function = NativeMAC.compile(word) else { return false }
        let xBase = xAddress & ~xMask, yBase = yAddress & ~yMask
        let xr = Self.x0 + Int((word >> 18) & 1), yr = Self.y0 + Int((word >> 16) & 1)
        let n = Int((word >> 3) & 1)
        var state = [accumulator(n), Int64(registerBank[xr]), Int64(registerBank[yr]),
                     Int64(xAddress & xMask), Int64(yAddress & yMask), Int64(xMask), Int64(yMask), 0, 0]
        state.withUnsafeMutableBufferPointer { context in
            dataRAM[0].withUnsafeBufferPointer { x in
                dataRAM[1].withUnsafeBufferPointer { y in
                    function(context.baseAddress!, x.baseAddress! + xBase, y.baseAddress! + yBase, Int64(count))
                }
            }
        }
        putAccumulator(n, state[0])
        resultFlags(state[0], overflow: state[8] != 0)
        if state[7] != 0 { registerBank[Self.sr] |= Self.limitFlag }
        registerBank[xr] = UInt32(state[1]); registerBank[yr] = UInt32(state[2])
        registerBank[Self.r0 + xn] = UInt32(xBase) + UInt32(state[3])
        registerBank[Self.r0 + yn] = UInt32(yBase) + UInt32(state[4])
        origin = programCounter; opcode = word; instructionCycles = 2
        if repeating {
            repeatOpcode = word
            repeatCount -= count
            registerBank[Self.lc] = UInt32(repeatCount)
        } else { registerBank[Self.lc] = UInt32(remaining - count) }
        compiledWords += count
        clocksLeft -= count * 2
        return true
    }

    /// Host debugger resume hook, not an emulation of an OnCE serial command.
    public mutating func resumeFromDebug() {
        guard debugHalted else { return }
        debugHalted = false
        clocksLeft = 0
    }

    public mutating func executeInstruction() {
        guard executionFault == nil, !debugHalted else { return }
        if stopped {
            guard irqA else { return }
            stopped = false
        }
        arbitrateInterrupt()
        guard !waitingForInterrupt else { return }
        let inVector = vectorWords > 0
        origin = inVector ? vectorAddress : programCounter
        instructionEnd = origin
        loopPassFinished = false
        opcode = repeatCount > 0 && origin == repeatPC ? (repeatOpcode ?? programWord(Int(origin))) : programWord(Int(origin))
        if repeatCount > 0 && origin == repeatPC { repeatOpcode = opcode }
        let repeating = repeatCount > 0 && origin == repeatPC
        let oldPC = programCounter
        programCounter = (origin + 1) & 0xFFFF
        instructionCycles = 2
        // FM A.9.6: move-written R/N/M values reach the AGU one instruction later.
        activeAddressMask = pendingAddressMask
        activeAddressValues = pendingAddressValues
        pendingAddressMask = 0
        let oldMultiplyMode = registerBank[Self.sr] & 0x4000 != 0
        activeMultiplyMode = pendingMultiplyMode ?? oldMultiplyMode
        pendingMultiplyMode = nil
        defer { activeAddressMask = 0; activeMultiplyMode = nil }
        execute(opcode)
        guard executionFault == nil else { programCounter = oldPC; return }
        if oldMultiplyMode != (registerBank[Self.sr] & 0x4000 != 0) { pendingMultiplyMode = oldMultiplyMode }
        if inVector {
            vectorWords -= 1
            if vectorWords == 0 { programCounter = interruptedPC }
            else { vectorAddress += 1; programCounter = oldPC }
        } else if repeating {
            repeatCount -= 1
            registerBank[Self.lc] = UInt32(repeatCount & 0xFFFF)
            if repeatCount > 0 { programCounter = repeatPC }
            else { registerBank[Self.lc] = repeatSavedLC; repeatOpcode = nil }
        }
        if !inVector { finishLoopPass() }
    }

    /// FM A-90: LA is compared when its word is fetched, so a jump or call ending there
    /// runs after the loop has been counted; `jump` calls this before it takes effect.
    private mutating func finishLoopPass() {
        guard !loopPassFinished, repeatCount == 0, registerBank[Self.sr] & Self.loopFlag != 0,
              instructionEnd == registerBank[Self.la] else { return }
        loopPassFinished = true
        if registerBank[Self.lc] == 1 { endLoop() }
        else {
            registerBank[Self.lc] = (registerBank[Self.lc] &- 1) & 0xFFFF
            programCounter = registerBank[Self.ssh]
        }
    }

    private mutating func fail(_ message: String) {
        executionFault = message
        faultAddress = origin
        faultInstruction = opcode
        isRunning = false
    }

    private mutating func nextWord() -> UInt32 {
        instructionEnd = programCounter
        let word = programWord(Int(programCounter))
        programCounter = (programCounter + 1) & 0xFFFF
        if vectorWords > 1 { vectorWords -= 1 }
        return word
    }

    private mutating func endLoop() {
        let saved = pop()
        registerBank[Self.sr] = (registerBank[Self.sr] & ~Self.loopFlag) | (saved.1 & Self.loopFlag)
        let loop = pop()
        registerBank[Self.la] = loop.0; registerBank[Self.lc] = loop.1
    }

    private mutating func execute(_ word: UInt32) {
        if word & 0xFF0000 == 0x0A0000 || word & 0xFF0000 == 0x0B0000,
           word & 0xFEC0FF != 0x0AC080, word & 0xFEC0F0 != 0x0AC0A0 {
            bitInstruction(word)
            return
        }
        switch word {
        case 0, 0x200000: return
        case 0x0C, 0x04:
            let frame = pop()
            programCounter = frame.0
            if word == 4 { registerBank[Self.sr] = frame.1 }
            instructionCycles = 4
            return
        case 0x08...0x0B:
            // DSP56000UM A-80–81, A-104–105: INC/DEC affect bit 0 of A0/B0.
            guard activeMultiplyMode != true else { return }
            let n = Int(word & 1), decrement = word & 2 != 0
            let before = accumulator(n), value = before + (decrement ? -1 : 1)
            putAccumulator(n, value)
            resultFlags(value, overflow: value < -(Int64(1) << 55) || value >= (Int64(1) << 55),
                        carry: decrement ? before == 0 : before == -1)
            return
        case 0x200: debugHalted = true; instructionCycles = 4; return
        case 0x84: resetPeripherals(); instructionCycles = 4; return
        case 0x86: waitingForInterrupt = true; return
        case 0x87: stopped = true; resetHost(); return
        case 0x8C: endLoop(); return
        case 0x06: latchInterrupt(Self.vecSoftwareInterrupt, true); return
        case 0x05: latchInterrupt(Self.vecBadOpcode, true); return
        default: break
        }
        if word & 0xFFFFF0 == 0x000300 {
            debugHalted = condition(Int(word & 15))
            instructionCycles = 4
        } else if word >= 0x100000 || word & 0xFE4000 == 0x080000 {
            parallelInstruction(word)
        } else if word & 0xFE0000 == 0x0C0000 {
            jump(to: word & 0xFFF, subroutine: word & 0x10000 != 0)
        } else if word & 0xFE0000 == 0x0E0000 {
            if condition(Int((word >> 12) & 15)) { jump(to: word & 0xFFF, subroutine: word & 0x10000 != 0) }
            instructionCycles = 4
        } else if word & 0xFEC0FF == 0x0AC080 {
            let field = (word >> 8) & 63
            let address = effectiveAddress(field).0
            jump(to: address, subroutine: word & 0x10000 != 0)
            instructionCycles = field >= 40 ? 6 : 4
        } else if word & 0xFEC0F0 == 0x0AC0A0 {
            let field = (word >> 8) & 63
            let address = effectiveAddress(field).0
            if condition(Int(word & 15)) { jump(to: address, subroutine: word & 0x10000 != 0) }
            instructionCycles = field >= 40 ? 6 : 4
        } else if word & 0xFF0000 == 0x060000 {
            let count: UInt32
            if word & 0x80 != 0 { count = ((word >> 8) & 255) | ((word & 15) << 8) }
            else if word & 0xC000 == 0xC000 { count = registerValue(Int((word >> 8) & 63)) & 0xFFFF }
            else {
                let address = word & 0x4000 == 0 ? (word >> 8) & 63 : effectiveAddress((word >> 8) & 63).0
                count = readWord(Int((word >> 6) & 1), address) & 0xFFFF
            }
            if word & 0x20 != 0 {
                repeatSavedLC = registerBank[Self.lc]
                repeatPC = programCounter; repeatOpcode = nil
                repeatCount = count == 0 ? 65536 : Int(count)
                registerBank[Self.lc] = count
                instructionCycles = 4
            } else {
                let end = nextWord() & 0xFFFF
                push(registerBank[Self.la], registerBank[Self.lc])
                push(programCounter, registerBank[Self.sr])
                registerBank[Self.la] = end; registerBank[Self.lc] = count
                registerBank[Self.sr] |= Self.loopFlag
                instructionCycles = 6
            }
        } else if word & 0xFF0F87 == 0x020000 || word & 0xFF0880 == 0x030000 {
            transferConditionally(word)
        } else if word & 0xFFE0C0 == 0x0100C0 {
            // DSP56000UM A-152–157, A-230–235: signed source times 2^-n.
            let shift = Int((word >> 8) & 31), n = Int((word >> 3) & 1)
            guard (1...23).contains(shift) else { fail("Reserved immediate multiply exponent"); return }
            guard activeMultiplyMode != true else { return }
            let source = [Self.y1, Self.x0, Self.y0, Self.x1][Int((word >> 4) & 3)]
            var value = Self.signed24(registerBank[source]) << (24 - shift)
            if word & 4 != 0 { value = -value }
            if word & 2 != 0 { value += accumulator(n) }
            var overflow = value < -(Int64(1) << 55) || value >= (Int64(1) << 55)
            if word & 1 != 0 {
                guard let result = rounded(value) else { return }
                value = result
                overflow = overflow || value < -(Int64(1) << 55) || value >= (Int64(1) << 55)
            }
            putAccumulator(n, value)
            resultFlags(value, overflow: overflow)
        } else if word & 0xFFFFC7 == 0x018040 {
            // DSP56000UM A-82–87: nonrestoring DIV iteration; only C, V, L change.
            guard activeMultiplyMode != true else { return }
            let n = Int((word >> 3) & 1)
            let divisor = Self.signed24(registerBank[[Self.x0, Self.y0, Self.x1, Self.y1][Int((word >> 4) & 3)]]) << 24
            let before = accumulator(n)
            let shifted = before * 2 + Int64(registerBank[Self.sr] & Self.carryFlag)
            let value = (before < 0) != (divisor < 0) ? shifted + divisor : shifted - divisor
            putAccumulator(n, value)
            var status = registerBank[Self.sr] & ~(Self.carryFlag | Self.overflowFlag)
            if value & (Int64(1) << 55) == 0 { status |= Self.carryFlag }
            if (before ^ shifted) & (Int64(1) << 55) != 0 { status |= Self.overflowFlag | Self.limitFlag }
            registerBank[Self.sr] = status
        } else if word & 0xFFF8F7 == 0x01D815 {
            // DSP56000UM A-240–241: incoming E/U/Z select the normalization step.
            guard activeMultiplyMode != true else { return }
            let status = registerBank[Self.sr], n = Int((word >> 3) & 1)
            let right = status & Self.extensionFlag != 0
            guard right || (status & (Self.unnormalizedFlag | Self.zeroFlag) == Self.unnormalizedFlag) else { return }
            let before = accumulator(n), value = right ? before >> 1 : before * 2
            putAccumulator(n, value)
            let r = Self.r0 + Int((word >> 8) & 7)
            registerBank[r] = (right ? registerBank[r] &+ 1 : registerBank[r] &- 1) & 0xFFFF
            resultFlags(value, overflow: !right && (before ^ value) & (Int64(1) << 55) != 0)
        } else if word & 0xFFE0F0 == 0x044010 {
            let n = Int((word >> 8) & 7), mode = Int((word >> 11) & 3)
            let offset = Int(Int16(bitPattern: UInt16(addressRegister(Self.n0 + n) & 0xFFFF)))
            writeMoveRegister(Self.r0 + Int(word & 15), stepped(n, mode < 2 ? offset : 1, backwards: mode & 1 == 0))
            instructionCycles = 4
        } else if word & 0xFF00E0 == 0x0500A0 {
            writeMoveRegister(Int(word & 31) + 32, (word >> 8) & 255)
        } else if word & 0xFF40E0 == 0x0440A0 {
            let control = Int(word & 31) + 32, other = Int((word >> 8) & 63)
            if word & 0x8000 != 0 { writeMoveRegister(control, registerValue(other)) }
            else { writeMoveRegister(other, registerValue(control)) }
        } else if word & 0xFF00A0 == 0x050020 {
            let ea = word & 0x4000 == 0 ? ((word >> 8) & 63, false) : effectiveAddress((word >> 8) & 63)
            let r = Int(word & 31) + 32, space = Int((word >> 6) & 1)
            if word & 0x8000 != 0 { writeMoveRegister(r, ea.1 ? ea.0 : readWord(space, ea.0)) }
            else { writeWord(space, ea.0, registerValue(r)) }
        } else if word & 0xFF40C0 == 0x070000 || word & 0xFF40C0 == 0x074080 {
            let ea = word & 0x4000 == 0 ? (word >> 8) & 63 : effectiveAddress((word >> 8) & 63).0
            let r = Int(word & 63)
            if word & 0x8000 != 0 { writeMoveRegister(r, readWord(Self.pMemory, ea)) }
            else { writeWord(Self.pMemory, ea, registerValue(r)) }
            instructionCycles = 6
        } else if word & 0xFF00FC == 0x0000F8 || word & 0xFF00FC == 0x0000B8 {
            let selector = word & 3, value = (word >> 8) & 255
            guard selector != 3 else { fail("Reserved immediate control destination"); return }
            let r = selector == 2 ? Self.omr : Self.sr
            let shift: UInt32 = selector == 0 ? 8 : 0 // EE: 00 MR, 01 CCR, 10 OMR.
            let mask: UInt32 = 255 << shift
            let result = word & 0x40 != 0 ? registerBank[r] | (value << shift) : registerBank[r] & ((value << shift) | ~mask)
            writeRegister(r, result)
        } else if word & 0xFE4000 == 0x084000 {
            peripheralMove(word)
        } else {
            fail("Unsupported instruction")
        }
    }

    private mutating func transferConditionally(_ word: UInt32) {
        // DSP56000UM A-284–287: full-width transfers; no condition code changes.
        let field = Int((word >> 4) & 7), n = Int((word >> 3) & 1)
        guard field == 0 || field >= 4 else { fail("Reserved conditional transfer source"); return }
        guard condition(Int((word >> 12) & 15)) else { return }
        let value = field == 0 ? accumulator(1 - n)
            : Self.signed24(registerBank[[Self.x0, Self.y0, Self.x1, Self.y1][field - 4]]) << 24
        putAccumulator(n, value)
        if word & 0x10000 != 0 {
            writeMoveRegister(Self.r0 + Int(word & 7), registerBank[Self.r0 + Int((word >> 8) & 7)])
        }
    }

    private mutating func peripheralMove(_ word: UInt32) {
        // DSP56000UM A-224–A-227: X/Y, program, and register MOVEP forms.
        let peripheralSpace = Int((word >> 16) & 1)
        let peripheralAddress = 0xFFC0 | (word & 63)
        let writing = word & 0x8000 != 0
        let field = (word >> 8) & 63
        let form = (word >> 6) & 3
        if form == 0 {
            let r = Int(field)
            guard (4...39).contains(r) || (57...63).contains(r) else {
                fail("Reserved MOVEP register"); return
            }
            if (r == Self.a || r == Self.b) && registerBank[Self.sr] & 0xC00 == 0xC00 {
                fail("Reserved accumulator scaling mode"); return
            }
            if writing {
                if r == Self.a || r == Self.b {
                    let scale = (registerBank[Self.sr] >> 10) & 3
                    let position = scale == 1 ? 47 : (scale == 2 ? 45 : 46)
                    for n in 0..<2 {
                        let value = accumulator(n)
                        if ((value >> position) ^ (value >> (position - 1))) & 1 != 0 {
                            registerBank[Self.sr] |= 0x80
                        }
                    }
                }
                let value = r == Self.a2 || r == Self.b2 ? registerBank[r] : registerValue(r)
                writeWord(peripheralSpace, peripheralAddress, value)
            } else { writeRegister(r, readWord(peripheralSpace, peripheralAddress)) }
            instructionCycles = r < 16 ? 4 : 6
        } else {
            let immediate = field == 52
            guard field >> 3 != 6 || field == 48 || (immediate && writing && form >= 2) else {
                fail("Reserved MOVEP effective address"); return
            }
            let space = form == 1 ? Self.pMemory : Int((word >> 6) & 1)
            let ea = effectiveAddress(field)
            if writing { writeWord(peripheralSpace, peripheralAddress, ea.1 ? ea.0 : readWord(space, ea.0)) }
            else { writeWord(space, ea.0, readWord(peripheralSpace, peripheralAddress)) }
            // Base timing plus mvp from Table A-9, excluding external wait states.
            instructionCycles = (form == 1 ? 8 : (immediate ? 2 : 4)) + (field >= 40 ? 2 : 0)
        }
    }

    private mutating func bitInstruction(_ word: UInt32) {
        // DSP56000UM: bit operations and conditional bit jumps.
        let bit = word & 31, form = (word >> 14) & 3, field = (word >> 8) & 63
        let branching = form == 3 ? word & 0xC0 == 0 : word & 0x80 != 0
        let operation = ((word >> 15) & 2) | ((word >> 5) & 1)
        let r = Int(field), space = Int((word >> 6) & 1)
        guard bit < 24 else { fail("Reserved bit number"); return }
        if form == 3 {
            guard (branching || word & 0xC0 == 0x40), (4...39).contains(r) || (57...63).contains(r) else {
                fail("Reserved bit-operation register"); return
            }
            if (r == Self.a || r == Self.b) && registerBank[Self.sr] & 0xC00 == 0xC00 {
                fail("Reserved accumulator scaling mode"); return
            }
        } else if form == 1 && field >> 3 == 6 && (branching || field != 48) {
            fail("Reserved bit-operation effective address"); return
        }
        instructionCycles = branching ? 6 : 4
        let address: UInt32
        switch form {
        case 0: address = field
        case 1:
            address = effectiveAddress(field).0
            if field >= 40 { instructionCycles += 2 }
        case 2: address = 0xFFC0 | field
        default: address = 0
        }
        if form == 3 && (r == Self.a || r == Self.b) {
            let scale = (registerBank[Self.sr] >> 10) & 3
            let position = scale == 1 ? 47 : (scale == 2 ? 45 : 46)
            for n in 0..<2 {
                let value = accumulator(n)
                if ((value >> position) ^ (value >> (position - 1))) & 1 != 0 {
                    registerBank[Self.sr] |= 0x80
                }
            }
        }
        let value: UInt32
        if form == 3 {
            value = r == Self.ssh && !branching && operation != 3 ? registerBank[r] : registerValue(r)
        } else { value = readWord(space, address) }
        let mask = UInt32(1) << bit
        if branching {
            let target = nextWord() & 0xFFFF
            if (value & mask != 0) == (word & 0x20 != 0) {
                let cycles = instructionCycles
                jump(to: target, subroutine: word & 0x10000 != 0)
                instructionCycles = cycles
                if word & 0x10000 == 0 && target == origin && form == 2 && space == 0 && address == 0xFFE9 && vectorWords == 0 && repeatCount == 0 && registerBank[Self.sr] & Self.loopFlag == 0 {
                    parked = true
                }
            }
            return
        }
        if form != 3 || r != Self.sr || operation == 3 {
            registerBank[Self.sr] = (registerBank[Self.sr] & ~Self.carryFlag) | (value & mask == 0 ? 0 : Self.carryFlag)
        }
        guard operation != 3 else { return }
        let result: UInt32
        switch operation {
        case 0: result = value & ~mask
        case 1: result = value | mask
        default: result = value ^ mask
        }
        if form != 3 { writeWord(space, address, result) }
        else if r == Self.a || r == Self.b {
            writeRegister(r, value)
            writeRegister(Self.a1 + r - Self.a, result)
        } else if r == Self.ssh {
            stack[Int(registerBank[Self.sp] & 15)].0 = result & 0xFFFF
            refreshStack()
        } else { writeRegister(r, result) }
    }

    private mutating func jump(to address: UInt32, subroutine: Bool) {
        if vectorWords == 0 { finishLoopPass() }
        if subroutine {
            if vectorWords > 0 {
                push(interruptedPC, registerBank[Self.sr])
                // FM §7.3: LF, T and scaling are cleared and the mask is raised to this interrupt's level.
                registerBank[Self.sr] = (registerBank[Self.sr] & ~0xAF00) | vectorMask
                // executeInstruction's vector completion must not restore the interrupted PC.
                interruptedPC = address & 0xFFFF
                vectorWords = 1
            } else { push(programCounter, registerBank[Self.sr]) }
        }
        programCounter = address & 0xFFFF
        instructionCycles = 4
    }

    private func condition(_ code: Int) -> Bool {
        let sr = registerBank[Self.sr]
        let c = sr & 1 != 0, v = sr & 2 != 0, z = sr & 4 != 0, n = sr & 8 != 0
        let u = sr & 16 != 0, e = sr & 32 != 0, l = sr & 64 != 0
        switch code {
        case 0: return !c
        case 1: return n == v
        case 2: return !z
        case 3: return !n
        case 4: return !z && (u || e)
        case 5: return !e
        case 6: return !l
        case 7: return !z && n == v
        case 8: return c
        case 9: return n != v
        case 10: return z
        case 11: return n
        case 12: return z || (!u && !e)
        case 13: return e
        case 14: return l
        default: return z || n != v
        }
    }

    private func stepped(_ n: Int, _ step: Int, backwards: Bool = false) -> UInt32 {
        let offset = backwards ? -step : step
        let current = Int(addressRegister(Self.r0 + n)), modifier = Int(addressRegister(Self.m0 + n))
        if modifier == 0xFFFF { return UInt32(truncatingIfNeeded: current + offset) & 0xFFFF }
        if modifier == 0 {
            func reversed(_ v: Int) -> Int {
                var result = 0
                for bit in 0..<16 { result |= ((v >> bit) & 1) << (15 - bit) }
                return result
            }
            // FM §4.3: the reverse-carry adder adds or subtracts the step from the MSB down.
            let mirrored = reversed(step & 0xFFFF)
            return UInt32(reversed((reversed(current) + (backwards ? -mirrored : mirrored)) & 0xFFFF))
        }
        var boundary = 1
        while boundary <= modifier { boundary <<= 1 }
        // FM §4.4.2.2.1: a multiple of the block size moves to the same place in another block.
        if offset & (boundary - 1) == 0 && offset != 0 { return UInt32(truncatingIfNeeded: current + offset) & 0xFFFF }
        let base = current & ~(boundary - 1), length = modifier + 1
        let relative = (current - base + offset) % length
        return UInt32(truncatingIfNeeded: base + (relative < 0 ? relative + length : relative)) & 0xFFFF
    }

    private mutating func effectiveAddress(_ field: UInt32) -> (UInt32, Bool) {
        let n = Int(field & 7), mode = Int(field >> 3)
        let address = addressRegister(Self.r0 + n)
        let offset = Int(Int16(bitPattern: UInt16(addressRegister(Self.n0 + n) & 0xFFFF)))
        switch mode {
        case 0: registerBank[Self.r0 + n] = stepped(n, offset, backwards: true)
        case 1: registerBank[Self.r0 + n] = stepped(n, offset)
        case 2: registerBank[Self.r0 + n] = stepped(n, 1, backwards: true)
        case 3: registerBank[Self.r0 + n] = stepped(n, 1)
        case 4: break
        case 5: return (stepped(n, offset), false)
        case 6:
            guard n == 0 || n == 4 else { fail("Reserved effective address"); return (0, false) }
            return (nextWord(), n == 4)
        default:
            let updated = stepped(n, 1, backwards: true)
            registerBank[Self.r0 + n] = updated
            return (updated, false)
        }
        return (address, false)
    }

    private mutating func parallelInstruction(_ word: UInt32) {
        // Evaluate the ALU before any move can change memory or peripheral state.
        let encodedOp = UInt8(truncatingIfNeeded: word)
        // A-150/A-228: all other Data ALU operations become NOPs; moves still execute.
        let op = activeMultiplyMode == true && ![0xD0, 0xE2, 0xC2, 0xF2].contains(encodedOp & 0xF7) ? 0 : encodedOp
        let result: SIMD8<UInt32>
        if op == 0 {
            result = SIMD8(registerBank[Self.a0], registerBank[Self.b0], registerBank[Self.a2], registerBank[Self.b2],
                           registerBank[Self.a1], registerBank[Self.b1], registerBank[Self.sr], 0)
        } else {
            let before = registerBank
            alu(op, inputs: before)
            result = SIMD8(registerBank[Self.a0], registerBank[Self.b0], registerBank[Self.a2], registerBank[Self.b2],
                           registerBank[Self.a1], registerBank[Self.b1], registerBank[Self.sr], 0)
            registerBank = before
        }
        guard executionFault == nil else { return }
        var destination: Int?, moved: UInt32 = 0
        var secondDestination: Int?, secondMoved: UInt32 = 0
        var extensionDestination: Int?
        if word & 0x800000 != 0 {
            // DSP56000UM A-202–A-205: 1wmm eeff WrrM MRRR.
            let xr = [Self.x0, Self.x1, Self.a, Self.b][Int((word >> 18) & 3)]
            let yr = [Self.y0, Self.y1, Self.a, Self.b][Int((word >> 16) & 3)]
            let xLoad = word & 0x8000 != 0, yLoad = word & 0x400000 != 0
            let comparison = Self.isComparison(op)
            let aluDestination = op == 0 || comparison ? -1 : Self.a + Int((op >> 3) & 1)
            guard !(xLoad && yLoad && xr == yr),
                  !(xLoad && xr == aluDestination), !(yLoad && yr == aluDestination) else {
                fail("Duplicate parallel destination"); return
            }
            let accumulatorSource = (!xLoad && xr >= Self.a) || (!yLoad && yr >= Self.a)
            if accumulatorSource {
                let scale = (registerBank[Self.sr] >> 10) & 3
                guard scale != 3 else { fail("Reserved accumulator scaling mode"); return }
                let position = scale == 1 ? 47 : (scale == 2 ? 45 : 46)
                for n in 0..<2 {
                    let value = accumulator(n)
                    if ((value >> position) ^ (value >> (position - 1))) & 1 != 0 {
                        registerBank[Self.sr] |= 0x80
                    }
                }
            }
            let xn = (word >> 8) & 7, yn = ((word >> 13) & 3) | ((xn ^ 4) & 4)
            let xm = (word >> 11) & 3, ym = (word >> 20) & 3
            let xa = effectiveAddress(((xm == 0 ? 4 : xm) << 3) | xn).0
            let ya = effectiveAddress(((ym == 0 ? 4 : ym) << 3) | yn).0
            moved = xLoad ? readWord(Self.xMemory, xa) : registerValue(xr)
            secondMoved = yLoad ? readWord(Self.yMemory, ya) : registerValue(yr)
            if xLoad { destination = xr } else { writeWord(Self.xMemory, xa, moved) }
            if yLoad { secondDestination = yr } else { writeWord(Self.yMemory, ya, secondMoved) }
        } else if word & 0xFFFF00 == 0x200000 { }
        else if word & 0xFFE000 == 0x204000 {
            _ = effectiveAddress((word >> 8) & 31)
        } else if word & 0xFC0000 == 0x200000 {
            destination = Int((word >> 8) & 31)
            moved = registerValue(Int((word >> 13) & 31))
        } else if word & 0xE00000 == 0x200000 {
            let r = Int((word >> 16) & 31)
            destination = r; moved = (word >> 8) & 255
            if (4...7).contains(r) || r == Self.a || r == Self.b { moved <<= 16 }
        } else if word & 0xF40000 == 0x400000 {
            // DSP56000UM A-198–201: paired X:Y transfers with one address update.
            let pair = Int(((word >> 17) & 4) | ((word >> 16) & 3))
            let loading = word & 0x8000 != 0, field = (word >> 8) & 63
            let comparison = Self.isComparison(op)
            let aluDestination = op == 0 || comparison ? -1 : Int((op >> 3) & 1)
            if loading && aluDestination >= 0 && (pair >= 6 || ((pair < 2 || pair == 4 || pair == 5) && pair & 1 == aluDestination)) {
                fail("Duplicate parallel destination"); return
            }
            guard word & 0x4000 == 0 || field >> 3 != 6 || field == 48 else {
                fail("Reserved long-move effective address"); return
            }
            let scale = (registerBank[Self.sr] >> 10) & 3
            guard loading || pair < 4 || scale != 3 else {
                fail("Reserved accumulator scaling mode"); return
            }
            let address = word & 0x4000 == 0 ? field : effectiveAddress(field).0
            let first = [Self.a1, Self.b1, Self.x1, Self.y1, Self.a1, Self.b1, Self.a, Self.b][pair]
            let second = [Self.a0, Self.b0, Self.x0, Self.y0, Self.a0, Self.b0, Self.b, Self.a][pair]
            if loading {
                destination = first; secondDestination = second
                moved = readWord(Self.xMemory, address)
                secondMoved = readWord(Self.yMemory, address)
                if pair == 4 || pair == 5 { extensionDestination = Self.a2 + (pair & 1) }
            } else {
                if pair >= 4 {
                    let position = scale == 1 ? 47 : (scale == 2 ? 45 : 46)
                    for n in 0..<2 {
                        let value = accumulator(n)
                        if ((value >> position) ^ (value >> (position - 1))) & 1 != 0 { registerBank[Self.sr] |= 0x80 }
                    }
                }
                if pair == 4 || pair == 5 {
                    var value = accumulator(pair & 1)
                    if scale == 1 { value >>= 1 }
                    if scale == 2 { value <<= 1 }
                    if value > 0x7FFFFFFFFFFF { value = 0x7FFFFFFFFFFF; registerBank[Self.sr] |= Self.limitFlag }
                    if value < -0x800000000000 { value = -0x800000000000; registerBank[Self.sr] |= Self.limitFlag }
                    moved = UInt32(truncatingIfNeeded: value >> 24) & 0xFFFFFF
                    secondMoved = UInt32(truncatingIfNeeded: value) & 0xFFFFFF
                } else {
                    moved = registerValue(first); secondMoved = registerValue(second)
                }
                writeWord(Self.xMemory, address, moved)
                writeWord(Self.yMemory, address, secondMoved)
            }
            if word & 0x4000 != 0 && field >= 40 { instructionCycles += 2 }
        } else if word & 0xC00000 == 0x400000 {
            let r = Int(((word >> 17) & 24) | ((word >> 16) & 7))
            let ea = word & 0x4000 == 0 ? ((word >> 8) & 63, false) : effectiveAddress((word >> 8) & 63)
            guard executionFault == nil else { return }
            let space = Int((word >> 19) & 1)
            if word & 0x8000 != 0 {
                destination = r; moved = ea.1 ? ea.0 : readWord(space, ea.0)
            } else { writeWord(space, ea.0, registerValue(r)) }
        } else if word & 0xF00000 == 0x100000 || word & 0xFE4000 == 0x080000 {
            // DSP56000UM A-180–186, A-192–197: memory plus register transfers.
            let classII = word & 0xF00000 == 0
            let space = Int((word >> (classII ? 15 : 14)) & 1)
            let field = (word >> 8) & 63
            let loading = !classII && word & 0x8000 != 0
            let acc = Self.a + Int((word >> (classII ? 16 : (space == 0 ? 17 : 19))) & 1)
            let memoryRegister = classII ? acc : [space == 0 ? Self.x0 : Self.y0, space == 0 ? Self.x1 : Self.y1, Self.a, Self.b][Int((word >> (space == 0 ? 18 : 16)) & 3)]
            let registerDestination = classII ? acc : (space == 0 ? Self.y0 : Self.x0) + Int((word >> (space == 0 ? 16 : 18)) & 1)
            let comparison = Self.isComparison(op)
            let aluDestination = op == 0 || comparison ? -1 : Self.a + Int((op >> 3) & 1)
            guard registerDestination != aluDestination && !(loading && memoryRegister == aluDestination) else {
                fail("Duplicate parallel destination"); return
            }
            guard field >> 3 != 6 || (!classII && (field == 48 || (field == 52 && loading))) else {
                fail("Reserved paired-move effective address"); return
            }
            let scale = (registerBank[Self.sr] >> 10) & 3
            guard scale != 3 else { fail("Reserved accumulator scaling mode"); return }
            let position = scale == 1 ? 47 : (scale == 2 ? 45 : 46)
            for n in 0..<2 {
                let value = accumulator(n)
                if ((value >> position) ^ (value >> (position - 1))) & 1 != 0 { registerBank[Self.sr] |= 0x80 }
            }
            let ea = effectiveAddress(field)
            secondDestination = registerDestination
            secondMoved = classII ? registerValue(space == 0 ? Self.x0 : Self.y0) : registerValue(acc)
            if loading {
                destination = memoryRegister
                moved = ea.1 ? ea.0 : readWord(space, ea.0)
            } else {
                writeWord(space, ea.0, registerValue(memoryRegister))
            }
            if field >= 40 { instructionCycles += 2 }
        } else { fail("Reserved parallel move"); return }
        guard executionFault == nil else { return }
        for r in Self.a0...Self.b1 { registerBank[r] = result[r - Self.a0] }
        registerBank[Self.sr] = result[6] | (registerBank[Self.sr] & 0xC0)
        if let destination { writeMoveRegister(destination, moved) }
        if let secondDestination { writeMoveRegister(secondDestination, secondMoved) }
        if let extensionDestination { writeRegister(extensionDestination, moved & 0x800000 == 0 ? 0 : 255) }
    }

    /// TST, CMP and CMPM leave their accumulator alone; groups 1–3 of the same columns
    /// are SBC, NOT, ROR and ROL, which write it.
    private static func isComparison(_ op: UInt8) -> Bool {
        op & 0xF7 == 3 || (op & 0x80 == 0 && (op & 0x70 == 0 || op & 0x40 != 0) && (op & 7 == 5 || op & 7 == 7))
    }

    /// Convergent rounding at the position the scaling mode selects (DSP56000UM A-258–259).
    private mutating func rounded(_ value: Int64) -> Int64? {
        let scale = (registerBank[Self.sr] >> 10) & 3
        guard scale != 3 else { fail("Reserved accumulator scaling mode"); return nil }
        let half = Int64(1) << (scale == 1 ? 24 : (scale == 2 ? 22 : 23)), unit = half * 2
        let sum = value + half
        return (sum & (unit - 1) == 0 ? sum & ~unit : sum) & ~(unit - 1)
    }

    private static func signed24(_ value: UInt32) -> Int64 {
        Int64(Int32(bitPattern: (value & 0xFFFFFF) << 8) >> 8)
    }

    private func accumulator(_ n: Int, bank: RegisterBank? = nil) -> Int64 {
        let bank = bank ?? registerBank
        let bits = UInt64(bank[Self.a2 + n] & 255) << 48 | UInt64(bank[Self.a1 + n]) << 24 | UInt64(bank[Self.a0 + n])
        return Int64(bitPattern: bits << 8) >> 8
    }

    private mutating func putAccumulator(_ n: Int, _ value: Int64) {
        let bits = UInt64(bitPattern: value)
        registerBank[Self.a0 + n] = UInt32(truncatingIfNeeded: bits) & 0xFFFFFF
        registerBank[Self.a1 + n] = UInt32(truncatingIfNeeded: bits >> 24) & 0xFFFFFF
        registerBank[Self.a2 + n] = UInt32(truncatingIfNeeded: bits >> 48) & 255
    }

    private mutating func resultFlags(_ value: Int64, overflow: Bool = false, carry: Bool? = nil) {
        let result = Int64(bitPattern: UInt64(bitPattern: value) << 8) >> 8
        var sr = registerBank[Self.sr] & ~UInt32(0x3E)
        if result == 0 { sr |= 4 }
        if result < 0 { sr |= 8 }
        let scale = (sr >> 10) & 3
        let signPosition = scale == 1 ? 48 : (scale == 2 ? 46 : 47)
        let integer = result >> signPosition
        if integer != 0 && integer != -1 { sr |= 32 }
        if ((result >> signPosition) ^ (result >> (signPosition - 1))) & 1 == 0 { sr |= 16 }
        if overflow { sr |= 0x42 }
        if let carry { sr = (sr & ~1) | (carry ? 1 : 0) }
        registerBank[Self.sr] = sr
    }

    private mutating func alu(_ op: UInt8, inputs: RegisterBank) {
        guard op != 0 else { return }
        let n = Int((op >> 3) & 1), group = Int((op >> 4) & 7), operation = Int(op & 7)
        if activeMultiplyMode == true {
            // DSP56000UM §3.4, Figs. 3-11–13: low limbs are unsigned, high limbs signed.
            // Algorithm-level partial products; undocumented Y0 corrections are not modeled.
            let lowX = Int64(inputs[Self.x0]), lowY = Int64(inputs[Self.y0])
            let highX = Self.signed24(inputs[Self.x1]), highY = Self.signed24(inputs[Self.y1])
            let previous = accumulator(n, bank: inputs), value: Int64
            switch op & 0xF7 {
            case 0xD0: value = lowX * lowY * 2
            case 0xE2: value = (previous >> 24) + highX * lowY * 2
            case 0xC2: value = previous + lowX * highY * 2
            case 0xF2: value = (previous >> 24) + highX * highY * 2
            default: return
            }
            putAccumulator(n, value)
            resultFlags(value, overflow: value < -(Int64(1) << 55) || value >= (Int64(1) << 55))
            return
        }
        let d = accumulator(n, bank: inputs), other = accumulator(1 - n, bank: inputs)
        var value: Int64 = d, write = true, carry: Bool?
        let mask: UInt64 = 0xFFFFFFFFFFFFFF
        if op & 0x80 != 0 {
            let pairs = [(4,4), (6,6), (5,4), (7,6), (4,7), (6,4), (5,6), (7,5)]
            let pair = pairs[group]
            value = Self.signed24(inputs[pair.0]) * Self.signed24(inputs[pair.1]) * 2
            if op & 4 != 0 { value = -value }
            if op & 2 != 0 { value += d }
            if op & 1 != 0 {
                guard let result = rounded(value) else { return }
                value = result
            }
        } else if op & 0xF7 == 0x13 { value = 0 }
        else if op & 0xF7 == 0x03 { write = false }
        else if op & 0xF7 == 0x16 {
            let shifted = Int64(bitPattern: UInt64(bitPattern: d * 2) << 8) >> 8
            value = shifted - other
            carry = (UInt64(bitPattern: shifted) & mask) < (UInt64(bitPattern: other) & mask)
            let overflow = (d < 0) != (shifted < 0) || value < -(Int64(1) << 55) || value >= (Int64(1) << 55)
            putAccumulator(n, value)
            resultFlags(value, overflow: overflow, carry: carry)
            return
        }
        else if [0x02, 0x06, 0x12].contains(op & 0xF7) {
            // DSP56000UM A-28–31, A-280–281: ADDR, SUBR and ADDL shift D before the sum.
            let left = op & 0x10 != 0, subtracting = op & 4 != 0
            let shifted = left ? Int64(bitPattern: UInt64(bitPattern: d * 2) << 8) >> 8 : d >> 1
            let lhs = UInt64(bitPattern: shifted) & mask, rhs = UInt64(bitPattern: other) & mask
            value = subtracting ? shifted - other : shifted + other
            carry = subtracting ? lhs < rhs : lhs + rhs > mask
            let overflow = (left && (d < 0) != (shifted < 0)) || value < -(Int64(1) << 55) || value >= (Int64(1) << 55)
            putAccumulator(n, value)
            resultFlags(value, overflow: overflow, carry: carry)
            return
        }
        else if op & 0xE3 == 0x21 {
            // DSP56000UM A-24–25, A-270–273: ADC and SBC take X or Y and the carry.
            let base = op & 0x10 == 0 ? Self.x0 : Self.y0, carryIn = inputs[Self.sr] & Self.carryFlag
            let source = (Self.signed24(inputs[base + 1]) << 24) | Int64(inputs[base])
            let lhs = UInt64(bitPattern: d) & mask, rhs = (UInt64(bitPattern: source) & mask) + UInt64(carryIn)
            value = op & 4 == 0 ? d + source + Int64(carryIn) : d - source - Int64(carryIn)
            carry = op & 4 == 0 ? lhs + rhs > mask : lhs < rhs
        }
        else if op & 0xF7 == 0x11 {
            guard let result = rounded(d) else { return }
            value = result
        }
        else if [0x17, 0x27, 0x37].contains(op & 0xF7) {
            // DSP56000UM A-242–243, A-262–265: NOT, ROR and ROL change A1/B1 only.
            let original = inputs[Self.a1 + n], carryIn = inputs[Self.sr] & Self.carryFlag
            var sr = inputs[Self.sr] & ~(Self.overflowFlag | Self.zeroFlag | Self.negativeFlag)
            let result: UInt32
            switch op & 0xF7 {
            case 0x17: result = ~original & 0xFFFFFF
            case 0x27:
                result = (original >> 1) | (carryIn << 23)
                sr = (sr & ~Self.carryFlag) | (original & 1)
            default:
                result = ((original << 1) & 0xFFFFFF) | carryIn
                sr = (sr & ~Self.carryFlag) | (original >> 23)
            }
            if result == 0 { sr |= Self.zeroFlag }
            if result & 0x800000 != 0 { sr |= Self.negativeFlag }
            registerBank[Self.a1 + n] = result
            registerBank[Self.sr] = sr
            return
        }
        else if op & 0xF7 == 0x26 { value = d < 0 ? -d : d }
        else if op & 0xF7 == 0x36 { value = -d }
        else if op & 0xF7 == 0x22 { value = d >> 1; carry = d & 1 != 0 }
        else if op & 0xF7 == 0x32 { value = d * 2; carry = d < 0 }
        else if op & 0xE7 == 0x23 {
            let original = inputs[Self.a1 + n], left = op & 0x10 != 0
            let shifted = left ? (original << 1) & 0xFFFFFF : original >> 1
            registerBank[Self.a1 + n] = shifted
            var sr = inputs[Self.sr] & ~UInt32(15)
            if shifted == 0 { sr |= Self.zeroFlag }
            if shifted & 0x800000 != 0 { sr |= Self.negativeFlag }
            if original & (left ? 0x800000 : 1) != 0 { sr |= Self.carryFlag }
            registerBank[Self.sr] = sr
            return
        }
        else if group >= 4 || ((group == 1 || group == 2 || group == 3) && (operation == 0 || operation == 4)) || (group == 0 && [1,5,7].contains(operation)) {
            let source: Int64
            switch group {
            case 0,1: source = other
            case 2,3:
                let base = group == 2 ? Self.x0 : Self.y0
                source = (Self.signed24(inputs[base + 1]) << 24) | Int64(inputs[base])
            default: source = Self.signed24(inputs[[Self.x0, Self.y0, Self.x1, Self.y1][group - 4]]) << 24
            }
            switch operation {
            case 0:
                value = d + source
                carry = (UInt64(bitPattern: d) & mask) + (UInt64(bitPattern: source) & mask) > mask
            case 1: putAccumulator(n, source); return // TFR: A-288, no arithmetic flags.
            case 4,5:
                value = d - source; write = operation == 4
                carry = (UInt64(bitPattern: d) & mask) < (UInt64(bitPattern: source) & mask)
            case 7:
                value = abs(d) - abs(source); write = false
                carry = abs(d) < abs(source)
            case 2,3,6:
                let lhs = inputs[Self.a1 + n], rhs = UInt32(truncatingIfNeeded: source >> 24) & 0xFFFFFF
                let result = operation == 2 ? lhs | rhs : (operation == 3 ? lhs ^ rhs : lhs & rhs)
                registerBank[Self.a1 + n] = result
                var sr = registerBank[Self.sr] & ~UInt32(14)
                if result == 0 { sr |= 4 }
                if result & 0x800000 != 0 { sr |= 8 }
                registerBank[Self.sr] = sr
                return
            default: fail("Unsupported ALU operation"); return
            }
        } else { fail("Unsupported ALU operation"); return }
        let overflow = value < -(Int64(1) << 55) || value >= (Int64(1) << 55)
        if write { putAccumulator(n, value) }
        resultFlags(value, overflow: overflow, carry: carry)
    }
}
