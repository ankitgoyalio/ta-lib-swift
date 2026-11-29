# TA-Lib development tools

The native SwiftPM product is `TALib`. SwiftPM compiles the checked-in source for
macOS 13 or later on Apple silicon and for iOS 16 or later. The reference checkout, Rust generator and C tools
are used during development. See [upstream license](../LICENSE-TA-Lib) for
the TA-Lib definitions and code used by the generator.

## Verify Apple platforms

Use full Xcode on Apple silicon macOS. Install CMake and prepare the pinned
upstream checkout as described below for the macOS comparison. The iOS checks
use the Xcode SDKs and the checked-in Swift package.

```sh
Tools/verify-platforms.sh macos
Tools/verify-platforms.sh ios-device
Tools/verify-platforms.sh ios-simulator YOUR_SIMULATOR_UDID
```

The macOS command runs the Swift test suite and the pinned upstream comparison.
It accepts an optional path to a pinned checkout outside `.build/upstream`.
The simulator command takes the UDID of an available iOS simulator and runs the
same Swift package test target, including tests for new functions as they land.

The macOS and iOS device commands also verify an independent SwiftPM consumer.
They stage only the production manifest and sources as its local `TALib`
dependency, check the Swift tools version and platform declarations, then verify
the linked arm64 binary's minimum OS. The macOS command runs the consumer's
public SMA call. The iOS device command cross-builds it with code signing disabled.

After pushing a release tag, run `Tools/verify-platforms.sh macos-tag 0.1.0`
to build and run the consumer with an exact GitHub dependency in a fresh
package directory. Pass the SwiftPM version without the `v` tag prefix.

## Format handwritten Swift

Install the local formatter and check a checkout with these commands.

```sh
brew install swiftformat
swiftformat --lint Package.swift Sources Tests Tools
```

Run the same command without `--lint` to apply formatting. The configuration
uses Swift 6 and excludes the generated catalog and regression registration.
The `SwiftFormat` CI job runs the same lint check with SwiftFormat 0.64.7.

To format staged Swift changes automatically when committing, enable the
repository's pre-commit hook.

```sh
brew install git-format-staged
git config --local core.hooksPath .githooks
```

## Generate Swift

Run these commands from the package root. Generation uses Rust and Cargo (see
`rust-toolchain.toml` in the reference checkout).

```sh
git clone --depth 1 --branch v0.8.3 https://github.com/TA-Lib/ta-lib.git .build/upstream
Tools/generate-swift.sh
Tools/generate-swift.sh .build/upstream --check
Tools/generate-swift.sh .build/upstream --slice 9
swift test
```

`Tools/upstream-revision` pins the exact commit. The generator runs as an
out-of-tree example of the upstream `ta_codegen` crate. It reuses the upstream
YAML and C parsers and streaming analysis, then lowers the batch and streaming
statements into Swift. The backend lowers SMA's rolling sum, EMA's
recursive state with automatic stabilization, MACD's three EMA passes, and
the candle Loop family’s lagged inputs and derived range rings. It rejects
unsupported IR.

Each `Tools/Codegen/manifests/<issue-number>.txt` lists one canonical
function identifier per line. The generator loads the pinned catalog, resolves the C
Batch and Stream bodies and validates each selected stream plan. Every run rebuilds
the Swift catalog and regression indexes from the union. `--slice` emits only that
slice's function files. `--check` verifies the complete union, including stale files.
Function files are emitted under `Sources/TALib/Generated` in directories
named for the pinned [TA-Lib function groups](https://ta-lib.org/functions/),
with spaces removed from the group names. The shared catalog index sits at
the root of `Generated`.

The generated wrappers use shared validation, public metadata and named dynamic
batch. Equivalent stateless Loop bodies lower directly from the analyzed IR. A
function can provide a kernel override in
`Tools/Codegen/swift_kernel/<NAME>.swift.kernel` for a specialized lowering.
The Swift override defines a Sendable `<NAME>Kernel` with these operations.

- `init(context: CalculationContext, optIn…: …)` captures options and settings.
- `static func batch(context: CalculationContext, in…: […], optIn…: …, range: ClosedRange<Int>)`
  receives a nonempty validated range clamped to Lookback. The kernel chooses
  its seed from that range and returns the generated batch values.
- `mutating func update(in…: …, index: Int)` advances one observation and
  returns the generated scalar or named result, wrapped in an optional for
  warm-up observations. It must return a value at and after Lookback.
- `func peek(in…: …, index: Int)` previews the next result from read-only state.

Candle kernels use `static func open(context:in…:optIn…:range:emit:)` to replay
the validated history in the Stream body’s seed order and capture its bounded
state. The emitted observations drive both Open and OpenAndFill. Their
single-bar update returns the result directly.

Use upstream argument names in kernel signatures. The generated public API uses
Swift labels and validates complete input observations before calling the kernel.

A DualMode plan with a common Batch and Stream path can supply two arm states
in `Tools/Codegen/swift_kernel/<NAME>.swift.dual`. Define `<NAME>ModeA` and
`<NAME>ModeB` with the same initializer, update, and peek signatures as a
kernel override. The generator uses the pinned plan’s predicate to select a
state and uses the shared Lookback to seed ranged batches and align outputs.
The MA Dispatch lowering reads the pinned enum and callee arguments. A
composed kernel can ask `CalculationContext.resolvedMALookback(_:_:)` for the
selected Lookback, call `MAKernel.batch` with a validated range, or seed an
`MAKernel` and advance it with indices relative to the seed. Pass
`MovingAverageType` and retain the same calculation context throughout.
MAVP groups the periods used by a Batch Calculation and seeds each group from
the common first output. Its Streaming Calculation advances the bank of
periods in lockstep. Slots borrow one price tape, while derived windows keep
their own storage. For a wide ALMA bank the tape serves only the selected
window.

The [catalog generation plan](../docs/design/catalog-generation.md) describes
the remaining shared lowering work.

## Compare with upstream

On Apple silicon macOS, install CMake and use an Xcode Swift toolchain.

```sh
Tools/compare-upstream.sh
Tools/compare-upstream.sh .build/upstream --slice 9
```

The full run reconciles the manifest and public Swift catalog with all 237
entries enumerated by the pinned C abstract API. It checks metadata, dynamic
Batch defaults, Lookback, Display Shift for every output, and streaming
registration, then runs the separate upstream
`--xlang-hash` and `--codegen` modes at seed 42. The hash gate also compares
Lookback, Batch, Open and OpenAndFill at parameter boundaries and under the two
automatic stabilization levels. The codegen gate compares offsets, counts,
values and return codes. It also replays upstream's hand-written fixture
arrays through Swift Batch, Open, Update and OpenAndFill and compares the
generated streaming corpus against the pinned C sidecar. The wire carries
floating-point bits. A slice run checks its own metadata and codegen cases.

### Numerical comparison

Output offsets, counts, integer results and validation outcomes must agree
exactly on every machine. Run the hash and codegen gates with Swift and pinned
C on the same Apple silicon Mac. Ordinary floating-point outputs must match
bit for bit in that run, including signed zeros. Compare Batch with C Batch
and stream operations with the corresponding C stream operation. The pinned
same-backend Batch-versus-stream check has its own signed-zero and NaN rules.

| Comparison | Maximum error for finite outputs |
| --- | --- |
| Same machine, ordinary arithmetic | Bitwise equality |
| Same machine, pinned scalar transcendental lane | `1e-9 * max(1, abs(reference))` absolute error |
| Same machine, pinned Apple vector Batch lane | Eight representable doubles, with matching signs for nonzero values |
| Across supported machines, ordinary arithmetic | `1e-12 * max(1, abs(reference))` absolute error |
| Across supported machines, transcendental arithmetic | `1e-9 * max(1, abs(reference))` absolute error |

Use the absolute-error rows with the pinned C value as the reference. In the
cross-machine ordinary comparison, two zero results must have the same sign.
The tolerance lanes accept NaNs by kind and infinities by sign. The Apple
vector rule compares C's vector Batch outputs with Swift's scalar libm
outputs. C stream outputs use the scalar rule where the pinned harness assigns
a transcendental lane. Cross-machine tolerances apply to separate value
comparisons on identical inputs, options and settings. Each machine's local
release run must still pass the exact hash gate and its pinned tolerance lanes.

EMA and MACD replay cases check
fixed and automatic stabilization, range-specific seeding, and insufficient
warm-up history. The MACD replay compares all three outputs bit for bit.
CDLDOJI checks integer outputs and offsets at default and custom settings,
including a zero average period. The generated candlestick patterns also run
the pinned predicate cases with five settings rows and exact Batch, Lookback,
Display Shift, Open, OpenAndFill, Update and Peek checks. The Hikkake
confirmation tapes include a Batch range that starts at confirmation and a
stream opened on the preceding detection. These fixtures use Python 3.

The adapter translates C's configuration protocol into immutable Swift
calculation contexts. Swift's owned results and `Double` API have no
caller-buffer or single-precision gate. The patch is applied to the build copy.

Run the pinned reference's own C regression suite from its build directory.

```sh
cmake -S .build/upstream -B .build/upstream-c -DCMAKE_BUILD_TYPE=Release
cmake --build .build/upstream-c --target ta_regtest --parallel
cd .build/upstream-c/bin
./ta_regtest --seed=42
```

## Benchmark against pinned C

On an idle Apple silicon Mac, run:

```sh
Tools/benchmark-upstream.sh .build/upstream
```

The benchmark builds both executables in release mode and compares typed public
Swift and pinned C for SMA, MACD and CDLDOJI. Each row reports median, minimum
and maximum nanoseconds per input observation or live update. It checks the
offset, count and bit fingerprint across measured trials and implementations.
The [release verification record](../docs/design/release-verification.md)
describes the dataset, timing boundaries and threshold decision.
