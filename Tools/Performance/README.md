# DSP56003 performance measurements

## Scope and result

This pass optimized DSP56003's interpreter against a captured MacXT guest playback workload. It does not implement a general-purpose JIT.

The measurements below are historical, before the jump-timing correction in `d6e739f`. The corrected emulator rejects the old fixed-clock trace. Use `/tmp/dsp56003-perf/jump-guest/replay.bin` for current validation; see **Jump-timing investigation** below. No new before/after speedup has been established. Older line references below refer to the pre-correction revision.

The final interleaved comparison of the saved `replay-before` and `replay-final` executables used seven rounds, alternating order, with one excluded warmup and five measured repetitions per invocation:

| Executable | Median of invocation medians |
| --- | ---: |
| Saved pre-optimization DSP56003 | 0.184059917 s |
| Final DSP56003 | 0.080753416 s |

That is 2.28x throughput (about 56% less time) on this replay, not a whole-machine speedup. This comparison reused the saved binaries; it was not a fresh rebuild of both revisions with the final harness. Raw observations: `/tmp/dsp56003-perf/paired-final.log`. Timing varied substantially across sessions; do not multiply the separate experiments' speedup ratios or treat them as universal gains.

Machine reported for the final comparison: Apple M4, macOS 27.2.1 (26B131), Apple Swift 6.4.2. Unrelated processes were not stopped.

## Reproduce the checked replay

From the DSP56003 repository root:

```sh
swiftc -O -whole-module-optimization Sources/DSP56003/*.swift Tools/Performance/main.swift -o /tmp/dsp56003-replay
/tmp/dsp56003-replay /tmp/dsp56003-perf/jump-guest/replay.bin 7
/tmp/dsp56003-replay /tmp/dsp56003-perf/jump-guest/replay.bin 7 interpreter
swift test -c debug
swift test -c release
```

The trace is a local validation artifact, **not bundled in this repository**. Those replay commands require that artifact. Capture instrumentation remains in the isolated `../MacXT-dsp56003-validation` checkout; the temporary exploration test is not part of this package. Retain the trace and logs outside `/tmp` if long-term reproducibility is required.

`main.swift:3–54` specifies the format and replay. Records are little-endian UInt64 values, kind in bits 56–63, register/address in bits 32–47, argument in bits 0–31:

| Kind | Action |
| --- | --- |
| 1 | tick by argument clocks |
| 2 | read host register, compare with recorded byte |
| 3 | write argument byte to host register |
| 4 | power-on reset |
| 5 | launch with argument chip mode |
| 6 | set memoryEnabled from nonzero argument |
| 7 | write program word at address |

Capture all relevant API calls in order from initialization. This format does not encode every public API, so it is not a general machine snapshot or arbitrary-workload recorder. It checks host reads and processor faults, not full internal state after every instruction. The checksum is a diagnostic aggregate, not a substitute for the per-read comparisons.

The timed region includes API dispatch, emulation, read checking, checksum calculation and fault checking. File loading, event decoding, CPU emulation, disk access and printing are outside it. Run zero is excluded. Every repetition starts with a new DSP56003. Any mismatch rejects the result.

The original pre-correction trace contains 330,889 events and 92,886 checked reads. All pre-correction final replay reads matched; checksum was 7806244575632199416. Native execution reports compiled=0. A separate seven-repetition final run had median 0.068475708 s; an interpreter-only three-repetition run had median 0.066603708 s. These sequential runs are not evidence of a significant difference between modes.

## Accepted changes

- `70b9cfb`: return from interrupt arbitration when the assembled request mask is empty, after checking host sources (`Sources/DSP56003/DSP56K.swift`).
- `310a932`: retain only the ALU's six accumulator words and SR as its result, rather than a full result register bank; skip ALU evaluation for NOP while preserving old-value move semantics (`Sources/DSP56003/DSP56K.swift`).
- `c994c30`: dispatch 0A/0B bit instructions before cold formats, excluding effective-address jump forms (`Sources/DSP56003/DSP56K.swift`).
- `4a4809b`: regression tests for host interrupt wakeup and retained register snapshots.
- `d236161`: checked replay harness.

Separate interleaved experiments measured the compact-result change at 0.109877541 → 0.088027875 s and early bit dispatch at 0.081039750 → 0.071553375 s (medians of invocation medians). These are within-experiment comparisons; different sessions had different system load.

## Rejected and deferred experiments

A whole-register SIMD64 storage experiment gave no measured benefit (0.106283834 → 0.107406875 s) and was reverted. A 256-slot word-keyed bit-field decode cache gave 0.072686167 s versus 0.071553375 s for simple early dispatch; it was not installed. Raw logs are `paired-storage.log`, `paired-snapshot.log` and `decode-experiment/paired.log` under `/tmp/dsp56003-perf`.

Instrumented instruction counts over two replay passes showed opcode 0AA984 at 2,852,026 executions and 0AA981 at 409,224. The hottest recorded DO body was `[0AA981, 000089, 08DFAB]`, entered 395,748 times; 000089 is an extension word, not a third instruction. This is branch/host-transfer work, not a MAC-heavy loop. Instrumented timings are not used as release performance measurements.

The existing native-loop entry is restricted to a single-word MAC form and guarded memory/addressing conditions (`Sources/DSP56003/DSP56K.swift`). No broader native compiler was implemented in this pass. A future host-polling/block optimization needs precise clock, interrupt, host-transfer and loop-exit behavior plus state-level differential tests; it must not simply discard busy-loop clocks. Additional MAC-heavy workloads are needed before choosing a larger arithmetic JIT.

## Validation after the final dispatch change

- All 100 tests pass in debug and release (`/tmp/dsp56003-perf/dispatch-debug.log`, `dispatch-release.log`).
- Release guest playback passed in the isolated validation checkout: 81,920 samples, 29,100 nonzero, peak 32,768, failure=none.
- Its entire 163,840-byte capture was compared with `/tmp/dsp56003-windowshade/baseline/audio.raw` and is byte-identical.
- Guest test time was 48.999 s, excluding the 95.30 s build. This single observation is not a controlled guest-speed comparison.

Guest command (requires the local validation checkout, disk image, ROM and temporary test):

```sh
mkdir -p /tmp/dsp56003-perf/dispatch-guest
MACXT_DF_HD=/tmp/dsp56003-windowshade/fresh.img \
MACXT_DF_AUDIO_REFERENCE=/tmp/dsp56003-windowshade/baseline/audio.raw \
MACXT_DF_OUT=/tmp/dsp56003-perf/dispatch-guest \
MACXT_DF_SCRIPT='run:1100;click:File Viewer;type:/NextApps/Terminal.app;key:2a;run:50;key:07+08;run:100;audioreset;type:sndplay /NextDeveloper/Demos/DarkForest.app/RipButton.snd;key:2a;run:200;dsp;audio' \
perl -e 'alarm 300; exec @ARGV' -- swift test --package-path ../MacXT-dsp56003-validation -c release --filter exploreDarkForest
```

Historical guest log: `/tmp/dsp56003-perf/dispatch-guest.log`; audio: `/tmp/dsp56003-perf/dispatch-guest/audio.raw`. The disk named `fresh.img` was used; do not substitute the previously failing `guest.img`.

## Jump-timing investigation

Commit `c3a3fb9` adds first-mismatch event/register/expected/actual/PC and per-register totals on stderr before rejecting a divergent replay.

Instruction stepping after bootstrap exposed a DSP56003 timing defect: `JMP >$A9` (`0AF080`) took four clocks rather than six. DSP56000 Family Manual Tables A-11/A-13 specify effective-address overhead for JMP/JSR/Jcc/JScc: indexed, predecrement and absolute-long addressing add two clocks to the base. Local reference: `/tmp/dsp56003-reference/core.txt:21157–21215` (manual pages A-303–304). Commit `d6e739f` applies that overhead to taken and untaken effective-address jumps (`Sources/DSP56003/DSP56K.swift`).

Three regression tests cover eight effective-address mode representatives, jump/call and taken/untaken cases, return addresses, short forms and split clock budgets (`Tests/DSPTests/JumpTimingTests.swift:5–59`). They reported 20 assertion failures before the correction. Afterward all 103 tests pass in debug and release. Logs: `jump-before.log`, `jump-debug.log`, `jump-release.log` under `/tmp/dsp56003-perf/divergence`.

The corrected emulator rejects the old trace at event 8,854: expected `0x81`, actual `0x00`, PC `0x78`; 1,504 mismatches (r2=195, r5=6, r6=639, r7=664). This is not a valid timing measurement. The original trace recorded host decisions under previous clock accounting. Its expected bytes and checks were not changed.

Fresh closed-loop guest validation used the guest command above with `MACXT_DF_OUT=/tmp/dsp56003-perf/jump-guest`. It passed with 81,920 samples, 29,100 nonzero, peak 32,768, failure=none. All 163,840 audio bytes match the baseline. Build time was 99.33 s and test time 77.138 s; these are not controlled speed comparisons. Log: `/tmp/dsp56003-perf/divergence/jump-guest.log`.

The fresh trace `/tmp/dsp56003-perf/jump-guest/replay.bin` has 331,356 events and 92,886 reads. Both enabled and interpreter-only DSP56003 replays match every read, checksum 8736095906292015643, compiled=0 (`jump-fresh.log`, `jump-fresh-interpreter.log`). This validates deterministic replay of the corrected guest run, not independent hardware equivalence.
