# TA-Lib v0.8.3 release verification

For [issue #21](https://github.com/ankitgoyalio/ta-lib-swift/issues/21), the
reference is TA-Lib v0.8.3 at `62021c1d14ef5499505af5547384cab509adf3fc`.
The 237 production implementations and the platform test suite came from
integration commit `1e695276707edac0dbeede0907ac6c963f84919a`. Verification ran
on an Apple M5 Pro (Mac17,16), macOS 27.2.1 (26B131), Xcode 27.2 (27B52),
Swift 6.4.2, Apple Clang 21.0.0 and CMake 4.5.1 on November 28, 2026.

## First public release

1. Pass the `Verify Swift package` workflow on the release candidate. It checks
   generation, the macOS consumer and Swift tests, pinned C parity, the iOS
   device build, and iOS simulator tests. Run the unmodified C suite and the
   Apple silicon benchmarks below and record the candidate revision and results.
2. Merge the verified candidate and push `v0.1.0` on the resulting `main`
   revision. The tag workflow repeats package verification and builds a fresh
   SwiftPM consumer using the exact version from GitHub. Reproduce the consumer
   check with `Tools/verify-platforms.sh macos-tag 0.1.0`.
3. After the tag checks pass, publish the GitHub release with the supported
   platforms, SwiftPM installation instructions, and a link to this record.

## Reproduce

From the Swift package root, use a checkout of the pinned revision.

```sh
Tools/generate-swift.sh .build/upstream --check
Tools/compare-upstream.sh .build/upstream
Tools/verify-platforms.sh macos .build/upstream
Tools/verify-platforms.sh ios-device
Tools/verify-platforms.sh ios-simulator YOUR_SIMULATOR_UDID
Tools/benchmark-upstream.sh .build/upstream
```

`verify-platforms.sh macos` includes the comparison command. To reproduce the
unaltered C suite independently:

```sh
cmake -S .build/upstream -B .build/upstream-c -DCMAKE_BUILD_TYPE=Release
cmake --build .build/upstream-c --target ta_regtest --parallel
cd .build/upstream-c/bin
./ta_regtest --seed=42
```

## Catalog and behavior

The full verification uses C's `TA_ForEachFunc` to check the exact set of 237
canonical identifiers against public Swift discovery, the manifest and the
typed stream adapters. It compares each Function Metadata record with the C
abstract API, including labels, ordered inputs and outputs, parameter defaults,
bounds, choice labels, Streaming Calculation availability and per-output
Display Shift capability. Every dynamic Batch Calculation accepts omitted
default parameters and returns all named empty series for empty aligned input.
The hash and codegen sweeps provide the nonempty Batch and Streaming
Calculation comparisons. The Swift behavior suite checks the shift-bearing
DPO, FRACTAL and ICHIMOKU APIs and their independent output alignment.

The pinned unmodified C suite passed at seed 42. Its allocation-failure test
requires Linux and was skipped by upstream on macOS. The Swift tests passed on
macOS and on the iOS 27.2 simulator, with 60 XCTest and 72 Swift Testing tests
on each at the initial integration revision. The grouped catalog at `fa6ee66`
passed 60 XCTest and 77 Swift Testing tests on each platform on November 29,
2026. The pinned unmodified C suite passed again at seed 42.

A standalone arm64 macOS 13 SwiftPM consumer built and ran its public
SMA assertion. The standalone arm64 iOS device consumer linked with a verified
iOS 16 deployment target and code signing disabled. The device check was a
cross-build.

The direct C driver forwards the hand-written Batch and Lookback assertions
that use `server_verify`, including custom settings. It also replays the
fixtures' own inputs through the Swift stream, comparing Open followed by
Update and OpenAndFill with a zero-anchored Batch Calculation on the same
bounded prefix used by upstream's stream check. The generated
streaming corpus checks short history on both openings, repeated and alternate
peeks, independent copies and retry after rejection. It submits NaN and both
infinities one series at a time to Peek and Update before retrying the same
index. Focused checks cover all of the signed zero-divisor rows from
`test_div_zero.c` through both Swift streaming paths and non-finite real
options from `test_stream_finite.c`. The Swift suite covers overlapping
immutable settings and copies that advance with different observations.

C caller-buffer capacity and aliasing, single precision, null pointers,
explicit handle destruction and the C-only `Advance` API have no Swift
equivalent. The pinned C suite still checks them. The Swift package's bounds,
owned results and value semantics are tested through its public API.
Swift additionally validates complete input arrays, which C expects callers
to provide already finite. The C fixture runner compares Swift's rejection
when a direct fixture supplies a non-finite array. It also compares the
finite IBS prefix on both backends. A Swift test checks the series and index
for IBS Batch, Open and OpenAndFill failures on the complete tape.

Ordinary same-machine values, integer outputs and alignments compare exactly.
The pinned scalar-transcendental lane uses
`abs(swift - c) <= 1e-9 * max(1, abs(c))`, with NaNs compared by kind and
infinities by sign. On Apple vector-math builds, the pinned vector Batch lane
uses eight representable doubles with matching signs for nonzero results.
OpenAndFill is compared with the matching C stream. The pinned same-backend
Batch versus stream assertion permits differences in signed zero and NaN
payloads. The evidence below is from one machine. For separate cross-machine
comparisons, apply the documented mixed absolute and relative error bounds to
ordinary and transcendental values and compare offsets, counts, integers, and
validation behavior exactly. See the [numerical comparison policy](../../Tools/README.md#numerical-comparison).

### Seed 42 evidence

The hand-written C phase recorded 8,268 comparisons through the Swift server.
The hash gate swept 237 functions and reported 714,742 Swift comparisons and
zero mismatches. It exercised 70,090 tolerance-lane calls, including 3,360
Apple vector-kernel Batch calls and 12 additional vector-kernel Golden Check
comparisons. The driver checked 2,833 Swift Lookback parameter vectors and
4,668 automatic-stabilization Lookbacks, of which 1,879 moved. The upstream
hash sweep uses its own fixed corpus seeds inside the driver.

The codegen gate passed 237 functions with zero failures and zero skips. It
recorded 16,162 stream replay legs and 3,454,466 peeked observations. The two
automatic stabilization levels compared 57,281 and 44,309 outputs after
moving Lookback, including transitive child calculations. The dedicated
candlestick fixtures passed 630 Batch, Lookback and Display Shift legs
and 310 stream legs covering all 61 Candlestick Patterns.

## Batch and streaming benchmarks

Both executables use a deterministic 262,144-observation OHLC tape generated
with binary fractions. At index `i` the close is
`80 + ((73*i + 13*(i/97)) % 4096)/128`, with integer division for `i/97`.
Open adds `((19*i) % 17 - 8)/16` to close. High is the larger of open and
close plus 0.5, and low is the smaller minus 0.25. SMA uses period 30,
MACD uses 12/26/9, and CDLDOJI uses the default candle settings. Stabilization
is at its default.

Release Swift calls the typed public API with its range, parameter, alignment
and finite-input validation and owned Batch results. Release C uses its public
Batch API and reuses caller-owned output buffers. Batch time includes the
call and divides by 262,144. Each stream opens on the first 256 observations
outside the timer, then times the public Update loop and stores each result in
prepared storage. Update time divides by 261,888. C reports and checks its
return codes in the timed loop. Both programs exclude input generation,
stream opening, closing, result fingerprinting and printing. After two
discarded warm-up trials, each program records nine trials using a monotonic
clock. The script requires matching offsets, counts and bit fingerprints
across implementations for every row.

| Function | Operation | C ns/bar, median (min–max) | Swift ns/bar, median (min–max) | Swift / C median |
| --- | --- | ---: | ---: | ---: |
| SMA | Batch | 1.026 (1.025–1.044) | 2.108 (2.104–2.128) | 2.05× |
| SMA | Update | 2.570 (2.535–2.778) | 2.823 (2.819–2.846) | 1.10× |
| MACD | Batch | 1.649 (1.648–3.185) | 8.118 (8.088–8.243) | 4.92× |
| MACD | Update | 3.226 (2.920–3.383) | 2.409 (2.393–2.452) | 0.75× |
| CDLDOJI | Batch | 1.023 (1.021–1.031) | 2.854 (2.835–2.951) | 2.79× |
| CDLDOJI | Update | 3.579 (3.568–3.613) | 7.183 (6.429–7.580) | 2.01× |

All six rows matched offsets, counts and output fingerprints. Swift batch
throughput was about 474 million observations per second for SMA, 123 million
for MACD and 350 million for CDLDOJI.

The benchmark covers three representative shapes on one chip and one tape.
Swift owns Batch output allocation and checks input validity, which are part
of the public cost users pay. The results establish an initial baseline. The
release gate remains behavioral, and quantitative thresholds need measurements
across more workloads and machines.
