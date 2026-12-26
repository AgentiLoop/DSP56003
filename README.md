# DSP56003

Original, independently written Swift DSP56003 emulator, developed from Motorola hardware documentation.

**Work in progress: not a complete or hardware-certified DSP56003 implementation.** Supported workloads and regression tests do not establish full processor conformance.

## Package and API

The package, product, and import name are `DSP56003`, with public `DSP56K` and `RegisterBank` types. Requires Swift 6 and macOS 14 or newer (`Package.swift:1–10`).

`scoreEnabled` and `phraseCompilerEnabled` jointly enable a guarded native ARM64 path for supported MAC loop bodies; other instructions use the interpreter. This is not a general-purpose JIT (`Sources/DSP56003/DSP56K.swift`; `Sources/DSP56003/NativeMAC.swift:19–86`).

`arctangentROM`, `compandingROM`, and `sineROM` expose separate tables. Native X ROM uses arctangent data; compatibility-mode X ROM uses companding data (`Sources/DSP56003/DSP56K.swift`).

`launch(chipMode:)` provides a compatibility alias from mode 1 to host bootstrap. After it, host bootstrap ends at 512 words or HF0, as on a DSP56001; after `launchNative` it ends at 4608 words or HF0. `launchNative(chipMode:)` uses native three-pin operating modes without that alias, and with `splitsExternalXY: true` keeps the NeXT board's separate external X and Y banks: modes 4/5 select host bootstrap, modes 1/7 use EPROM bootstrap shortcuts, and mode 6 reports unsupported SCI bootstrap (`Sources/DSP56003/DSP56K.swift`).

## Implemented functionality

- Register storage, 56-bit accumulators, stack, reset state, and memory access (`Sources/DSP56003/Storage.swift:1–14`; `Sources/DSP56003/DSP56K.swift`).
- 4608-word internal program RAM (512 words in compatibility mode, with P:$200 up external as on a DSP56001), X/Y RAM, data ROM overlays, and optional shared external RAM, with compatibility-mode split X/Y mapping (`Sources/DSP56003/DSP56K.swift`).
- Host bootstrap, byte registers, double-buffered transfers, and host request signaling (`Sources/DSP56003/DSP56K.swift`).
- Interrupt arbitration, WAIT/STOP, REP/DO, jumps, calls, and instruction-level DEBUG/DEBUGcc halt with a resume hook (`Sources/DSP56003/DSP56K.swift`).
- MOVEP, control/program moves, bit operations, and conditional bit branches (`Sources/DSP56003/DSP56K.swift`).
- Register, immediate, long, dual X/Y, and class-I/class-II parallel moves, with old-value ALU/move ordering (`Sources/DSP56003/DSP56K.swift`).
- Arithmetic including ADC/SBC, ADDL/ADDR/SUBL/SUBR and RND, logical and rotate operations, conditional transfers (Tcc), immediate multiply, rounding in all scaling modes, DIV/NORM, and algorithm-level double-precision multiply sequences (`Sources/DSP56003/DSP56K.swift`).
- Delayed move-written address-register visibility and multiply-mode transitions (`Sources/DSP56003/DSP56K.swift`).
- Effective-address jump/call timing overhead for indexed, predecrement, and absolute-long forms (`Sources/DSP56003/DSP56K.swift`).
- Diagnostic execution stops for unsupported operations; parallel ALU evaluation precedes move side effects (`Sources/DSP56003/DSP56K.swift`).

## Important remaining work

- Complete instruction coverage and conformance. Undefined opcodes stop execution with a diagnostic instead of raising the illegal-instruction interrupt.
- SCI bootstrap is explicitly unsupported (`Sources/DSP56003/DSP56K.swift`).
- Peripheral modeling remains limited. SCI/SSI/timer/PWM/watchdog/PLL operation and complete DMA sequencing are not implemented; stored peripheral values and request flags are not complete device engines (`Sources/DSP56003/DSP56K.swift`).
- The serial OnCE command interface is not modeled (`Sources/DSP56003/DSP56K.swift`).
- Double-precision multiplication uses algorithm-level partial products; undocumented Y0 corrections are not modeled (`Sources/DSP56003/DSP56K.swift`).
- Pipeline behavior, cycle timing, interrupt edge cases, instruction legality, and condition codes require further independent validation. Timing corrections and focused tests do not establish full cycle accuracy.
- Fault atomicity is not guaranteed for every instruction. Native execution covers a restricted MAC loop form, not arbitrary instruction blocks.

## Build and validation

Run `swift build`, `swift test`, and `swift test --configuration release` from this directory.

The suite has 127 XCTest tests. Regression coverage includes addressing, host transfers, interrupts, arithmetic, parallel moves, loops, native-loop execution, and split clock budgets. These are focused regressions, not complete processor certification.

A closed-loop guest playback integration test also passed: 81,920 samples, with all 163,840 captured audio bytes matching the saved baseline. A fresh 331,356-event replay matched all 92,886 host reads in both enabled and interpreter-only execution. This establishes reproducibility for that workload, not independent hardware equivalence. The corrected timing rejects the older fixed-clock trace; its expected bytes were not changed (`Tools/Performance/README.md`, “Jump-timing investigation”).

The guest capture and logs are local validation artifacts, not bundled test fixtures. Current trace: `/tmp/dsp56003-perf/jump-guest/replay.bin`. Preserve artifacts outside `/tmp` for durable reproducibility.

## Hardware references

- Motorola **DSP56003/005 User's Manual**, document `DSP56005UM`, especially memory/operating modes, host interface, and Appendix A data ROM listings.
- Motorola **DSP56000 Family Manual**, document `DSP56000UM`, especially the programming model and Appendix A instruction definitions.
- Motorola **DSP56001/D**, Appendix C, for compatibility-mode companding ROM data (`Sources/DSP56003/DataROM.swift:40–53`).

ROM verification during development matched all 256 arctangent entries and the 255 sine entries printed in the extracted manufacturer listing. The missing printed S_69 entry is generated by the same sine formula as the rest of the table; it was not independently checked against a printed value. Companding data is independently generated, with all 256 words checked against the manufacturer listing (`Sources/DSP56003/DataROM.swift:3–59`).
