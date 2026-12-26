import Darwin
import Foundation

/// Compiles an internal-RAM MAC/dual-load instruction into an ARM64 counted loop.
/// The caller proves the ring bounds and handles loop boundaries and clock budgets.
final class NativeMAC: @unchecked Sendable {
    typealias Function = @convention(c) (UnsafeMutablePointer<Int64>, UnsafePointer<UInt32>, UnsafePointer<UInt32>, Int64) -> Void
    private static let shared = NativeMAC()
    private let lock = NSLock()
    private var region: UnsafeMutableRawPointer?
    private var used = 0
    private var functions: [UInt32: Function] = [:]
    private let capacity = 65536

    static func compile(_ word: UInt32) -> Function? {
        shared.function(word)
    }

    private func function(_ word: UInt32) -> Function? {
        #if arch(arm64)
        lock.lock()
        defer { lock.unlock() }
        if let function = functions[word] { return function }
        // Both moves load data registers, both addresses postincrement, unrounded MAC.
        guard word & 0xF09883 == 0xF09882,
              (word >> 18) & 3 < 2, (word >> 16) & 3 < 2 else { return nil }
        let pairs = [(4,4), (6,6), (5,4), (7,6), (4,7), (6,4), (5,6), (7,5)]
        let pair = pairs[Int((word >> 4) & 7)]
        let xr = 4 + Int((word >> 18) & 1), yr = 6 + Int((word >> 16) & 1)
        guard [xr, yr].contains(pair.0), [xr, yr].contains(pair.1) else { return nil }
        var code: [UInt32] = []
        func emit(_ word: UInt32) { code.append(word) }
        // Context slots: accumulator, X operand, Y operand, X index, Y index,
        // X ring mask, Y ring mask, any overflow, last overflow. Indices are relative.
        func load(_ r: UInt32, _ slot: UInt32) { emit(0xF9400000 | (slot << 10) | r) }
        func store(_ r: UInt32, _ slot: UInt32) { emit(0xF9000000 | (slot << 10) | r) }
        for r: UInt32 in 4...10 { load(r, r - 4) }
        emit(0xD280000B) // mov x11,#0: sticky overflow
        let loop = code.count
        // Sign extend the 24-bit source registers.
        emit(0x93405CA5) // sbfx x5,x5,#0,#24
        emit(0x93405CC6) // sbfx x6,x6,#0,#24
        let lhs: UInt32 = pair.0 == xr ? 5 : 6, rhs: UInt32 = pair.1 == xr ? 5 : 6
        emit(0x9B007C0C | (rhs << 16) | (lhs << 5)) // mul x12,lhs,rhs
        emit(0x8B0C018C) // add x12,x12,x12: fractional product
        if word & 4 != 0 { emit(0xCB0C03EC) } // neg x12,x12
        emit(0x8B0C0084) // add x4,x4,x12
        emit(0x9340DC8C) // sbfx x12,x4,#0,#56: wrapped accumulator
        emit(0xEB0C009F) // cmp x4,x12
        emit(0x9A9F07ED) // cset x13,ne: this instruction overflowed
        emit(0xAA0D016B) // orr x11,x11,x13
        emit(0xAA0C03E4) // mov x4,x12
        emit(0xB8677825) // ldr w5,[x1,x7,lsl #2]
        emit(0xB8687846) // ldr w6,[x2,x8,lsl #2]
        emit(0x910004E7) // add x7,x7,#1
        emit(0x91000508) // add x8,x8,#1
        emit(0x8A0900E7) // and x7,x7,x9
        emit(0x8A0A0108) // and x8,x8,x10
        emit(0xF1000463) // subs x3,x3,#1
        let displacement = UInt32(truncatingIfNeeded: loop - code.count) & 0x7FFFF
        emit(0x54000001 | (displacement << 5)) // b.ne loop
        for r: UInt32 in 4...8 { store(r, r - 4) }
        store(11, 7)
        store(13, 8)
        emit(0xD65F03C0) // ret
        let bytes = code.count * MemoryLayout<UInt32>.stride
        guard used + bytes <= capacity else { return nil }
        if region == nil {
            let allocation = mmap(nil, capacity, PROT_READ | PROT_WRITE | PROT_EXEC,
                                  MAP_PRIVATE | MAP_ANON | MAP_JIT, -1, 0)
            guard allocation != MAP_FAILED else { return nil }
            region = allocation
        }
        guard let destination = region?.advanced(by: used) else { return nil }
        // Apple's per-thread JIT write protection; never writable and executable together.
        pthread_jit_write_protect_np(0)
        code.withUnsafeBytes { destination.copyMemory(from: $0.baseAddress!, byteCount: bytes) }
        pthread_jit_write_protect_np(1)
        sys_icache_invalidate(destination, bytes)
        let function = unsafeBitCast(destination, to: Function.self)
        functions[word] = function
        used += bytes
        return function
        #else
        return nil
        #endif
    }

    deinit {
        if let region { munmap(region, capacity) }
    }
}
