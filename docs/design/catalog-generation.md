# Catalog generation plan

[ADR 0005](../adr/0005-scale-swift-generation.md) applies the prototype decision in [ADR 0003](../adr/0003-prototype-swift-code-generation.md) to the remaining slices of [issue #2](https://github.com/ankitgoyalio/ta-lib-swift/issues/2). The reference is TA-Lib v0.8.3 at `62021c1d14ef5499505af5547384cab509adf3fc`, as recorded in [Tools/upstream-revision](../../Tools/upstream-revision). The Swift package remains independent under [ADR 0001](../adr/0001-independent-native-swift-package.md). Public behavior follows [ADR 0004](../adr/0004-swift-calculation-api.md).

## Prototype evidence

The prototype integration tip is `b9d0503597670bc50e15ce1074d4ac458246b3f0`. The macOS regression run at seed 42 passed batch and streaming for each function. The replay columns count bitwise stream legs and bars peeked by the harness.

| Function | Replay legs | Bars peeked | What the implementation establishes |
| --- | ---: | ---: | --- |
| SMA | 62 | 13,551 | A batch accumulation and a bounded trailing ring can share generated arithmetic. Explicit ranges use preceding observations, and a stream copy keeps its own history. |
| EMA | 78 | 16,741 | Recursive batch seeding starts relative to the requested range and includes fixed or automatic stabilization. The stream carries scalar state. Fused arithmetic and the period-one identity preserve the reference result, including signed zero. |
| MACD | 78 | 16,263 | Three EMA states can share a recurrence while retaining separate seed positions. Named outputs share one Output Offset. Swapped fast and slow periods, signal period one, and stabilization expose differences between the standalone EMA seed and MACD's signal seed. |
| CDLDOJI | 100 | 22,490 | Four aligned price inputs and an integer output fit the same API shell. A derived ring carries candle ranges. Each stream retains its candle setting, including the zero-average-period case. |

SMA and CDLDOJI share a small IR renderer with a single-output, single-ring interface. EMA extracts its seed, stabilization expressions, and recurrence from specific IR shapes. MACD verifies its IR transitions and uses the EMA state primitive, with explicit initialization in the template. Each function still has a wrapper template. Generation and comparison entry points enumerate the four functions, and the regression server and C sidecar dispatch by function. Extending those lists and templates across the catalog would duplicate argument handling and make parity fixes harder to apply consistently.

The pinned upstream XML and YAML each describe 237 functions. The upstream `stream-census` derived 26 T1, 43 T2, 112 T3, 27 T4, and 29 TC streams with zero declaration mismatches. The C baseline passed 103 regression groups and the C codegen control passed 237 comparisons. The census establishes that the upstream analyzer has a plan for each function. The Swift evidence covers the four prototypes, including 34 passing public API tests.

### Reproduce the prototype checks

From the prototype integration tip or a descendant with the same tooling, set `PINNED_CHECKOUT` to the pinned upstream checkout. Use Apple silicon macOS, Xcode, CMake, and the pinned Rust toolchain. See [Tools/README.md](../../Tools/README.md) for setup.

```sh
Tools/generate-swift.sh "$PINNED_CHECKOUT" --check
Tools/verify-platforms.sh macos "$PINNED_CHECKOUT"
Tools/verify-platforms.sh ios-device
```

The generation check compares all four checked-in files. The macOS command stages an independent consumer with only the production manifest and sources as its dependency, builds it using SwiftPM, checks the arm64 macOS 13 minimum, and runs its public SMA call. It then runs the public Swift tests and the pinned C driver against the Swift server. The device command stages the same consumer and verifies an arm64 iOS 16 build. Simulator runtime coverage is tracked in #8 and #21.

Run `cargo run --locked --manifest-path ta_codegen/generator/Cargo.toml -- stream-census` from the pinned checkout to reproduce the C-lane stream plan census.

## Generator and package seams

1. **Source and selection.** Extend the out-of-tree Rust entry point in `Tools/Codegen`. Load definitions, enums, helpers, and the callee registry using the pinned generator's loading sequence. Start with the pinned C resolution lane as the behavioral reference. Resolve Batch and Stream independently with `FuncDef::resolved_for` and derive the stream plan through `validate_streamable` with callee lookup. Record the selected alternates in generated provenance. This preserves both the C-specific Batch extrema paths and the shared Stream alternates. A Swift-specific alternate needs an explicit selection and reference cases that exercise the reason for it.
2. **Shared lowering and API.** Lower statements, helpers, typed expressions, and builtins in common code. Reuse the pinned generator's cleanup, numeric typing, and FMA selection. Preserve operation order and use `Double.addingProduct` with the selected operands for fused operations. Generate the `CalculationContext` methods, ordered inputs and outputs, defaults and bounds, Lookback, Display Shift, and `FunctionDefinition` adapters from the same definitions. Use upstream abstract rows and price-bundle projection for canonical names and component mappings, then compare against the independent C abstract API. Generate typed named results with one shared Batch Output Offset, including heterogeneous integer and real fields when required. Dynamic batch adapters decode named values and call the typed method. Preserve discrete enum values and validate parameter combinations in the typed call. Display Shift is queried per output where the reference defines it and is independent of Output Offset.
3. **Validation and composition.** Keep `Validation`, `CalculationError`, `BatchResult`, and settings in the Swift runtime. Generated wrappers use shared range, alignment, finite-observation, parameter, and history checks. Perform validation at the public boundary and pass validated arguments, resolved settings, and an explicit range or seed position into internal kernels. Composed functions call those kernels directly with the callee's required offsets and history. This avoids repeated input scans and preserves the seed trajectory of calls inside the pinned algorithm. Preserve reference outputs from valid finite inputs, including NaN or infinity where produced.
4. **Materialization.** Add one checked-in function manifest per slice under `Tools/Codegen` listing canonical IDs with working public Batch and Streaming Calculations. A slice updates its own manifest and generated function files. The generator reads the sorted union, checks for duplicate and unknown IDs, and emits one file per function under `Sources/TALib/Generated` in a directory named for its pinned TA-Lib group. Generate the index of `FunctionDefinition` values and the development harness registration from that same union. Keep the handwritten lookup and dispatch logic stable. The exact-set check in #21 compares the union with the pinned catalog. Support an optional `--slice <issue-number>` selector for regenerating function files and replaying reference cases. Rebuild indexes from the complete union on every generation run and provide a whole-union `--check` that detects changed, missing, and stale generated files. A requested function with an unsupported shape fails with its identifier, tier, and unsupported construct.

Own function-specific tests, helper adaptations, and any exceptional lowering in the assigned slice. Prefer shared lowering for a new IR construct or a plan used by multiple functions. Use a small keyed kernel override when the pinned structure requires specialized initialization or lowering that the shared emitter cannot express cleanly. Document the selected upstream body and invariant at the override, and verify it through the same public API and parity harness. Keep settings, metadata, and registration on the common path for overrides.

## Streaming plans and settings

| Upstream plan | Swift lowering |
| --- | --- |
| Loop, T1–T4 | Emit distinct initialization, warm-up, and step code from the analyzed plan. Carry scalars, lags, trailing or derived rings, windows, circular storage, and extrema state as required. Preserve absolute indices, ties, and expiry for extrema. Use bounded storage where the plan does. |
| Dispatch | Select the typed callee state when opening, for example MA's type arms and identity fast path. Forward its settings and inputs and retain the selected state in a Swift value. |
| Composed | Emit the producer and child states, intermediate values, and per-stage warm-up and alignment described by the plan. For example, ADXR delays an ADX result, while STOCH feeds an extrema producer into subsequent smoothing. |
| DualMode | Select the parameter-dependent state and transition at opening. Exercise both modes and their boundary values, for example MINUS_DI and TRIMA. |
| PeriodBank | Advance the MAVP per-period MA states in lockstep and select by the clamped period for the current observation. Reuse the plan's shared price-history tape where indicated. Verify period changes, settings, and the cost across the supported period interval. |

A stream owns its captured configuration and advancing state. Validate the complete observation before committing any mutation, including child states. A peek computes a candidate result with read-only state or isolated temporary writes. For buffers, preserve copy isolation and keep the common peek path free of full buffer copies. Open and OpenAndFill must follow the Stream plan and expose its first result and alignment. Batch and Stream may take different upstream paths, so compare each with its matching C operation.

Model stabilization as immutable settings addressed by the reference unstable-period ID. Preserve the existing EMA conveniences and defaults. Resolve fixed and automatic values with the specific function and options in use, including child IDs in composed calculations. Model candle settings separately by reference candle-setting type with range, average period, and factor, preserving the existing BodyDoji API. Emit the lookback dependencies and derived reads for all referenced settings, including lagged candles and zero periods. Calculation contexts and open streams can use different configurations concurrently. Mutable C reference settings stay inside the development oracle and are set or reset for each comparison case.

## Regression seams and release gates

- Keep the pinned C driver and corpus as the oracle. Extend `Tools/Regression` in a separate development package. Generate case registration, named wire input and output bindings, and typed stream adapters from the selected definitions. Route batch through public dynamic invocation, stream operations through public typed calls, and metadata checks through public discovery. Reuse one transport and replay driver for Open, OpenAndFill, Update, and Peek. Use the pinned C stream APIs through the development sidecar, using generated call bindings plus targeted fixtures for cases such as non-default settings. Keep sentinels, reversed ranges, C return codes, and hexadecimal floating-point encoding at the transport boundary.
- Each slice contributes named public tests and reference cases for its specific behavior. Compare exact Output Offset, count, integer outputs, and validation behavior. Compare ordinary same-machine floating-point values by bits. Keep the pinned transcendental comparison lane and document the applicable transcendental and cross-machine tolerances and any scalar versus Apple vector math distinction. Preserve separate range-stability tests with reference seed trajectories. Adapt shared C-only assertions to Swift, including settings isolation, independent stream copies, repeated peeks, short history, and retry after rejection.
- Run explicit per-slice comparisons at a reproducible seed during development. Count and inspect passes, failures, skips, and exercised stream legs. Replace the prototype's hard-coded probe selections and Swift exclusions with supported protocol coverage for the union. Record C-specific surfaces such as buffer capacity and single precision as inapplicable to Swift's owned results and `Double` API. Keep shared behavioral assertions covered.
- #21 reconciles all 237 identifiers, metadata, and API capabilities with the pin, runs the full pinned regression suite and Swift cross-language comparisons on Apple silicon macOS, and verifies the adapted C-only behavior cases. Exercise the pinned cross-language bitwise gate and its tolerance lane for Swift. Require the Swift behavior suite on the iOS simulator and a device build. Benchmark public Batch Calculation throughput and Streaming Calculation update cost against pinned C on Apple silicon, including Swift input validation, and record whether quantitative thresholds are justified. All catalog and parity requirements apply before the first public release.

## Ownership and integration

#9 lands the common generator and harness contracts first as a separately mergeable commit. Exercise them through one function from the slice and rerun the four prototypes before other slices branch from that commit. Keep prototype kernel paths available until shared lowering can replace them with parity evidence. Each subsequent ticket owns its manifest, assigned per-function output, and tests. Shared plan and settings owners in the table can land focused commits on the integration branch before finishing their catalog slice so consumers can merge the same code. These handoffs use the existing ticket graph.

| Ticket | Depends on | Shared work and first cases |
| --- | --- | --- |
| [#8](https://github.com/ankitgoyalio/ta-lib-swift/issues/8) | #3 | Own the Apple verification commands and standalone consumer. Pick up the union automatically through the shared entry points. |
| [#9](https://github.com/ankitgoyalio/ta-lib-swift/issues/9) | #7 | Own the shared loader, generation and registration contracts, harness transport and replay, common API emission, and Loop lowering for basic and extrema paths. Start with ADD for aligned inputs, then MAXINDEX or MINMAXINDEX for integer indices and ties. Cover declared price components and the math comparison lane. |
| [#10](https://github.com/ankitgoyalio/ta-lib-swift/issues/10) | #7 | Own reusable rolling-window and order-statistic lowering, and the Composed lowering with STDDEV. Land the Composed contract for #11 and later slices. |
| [#11](https://github.com/ankitgoyalio/ta-lib-swift/issues/11) | #7 | Own shared stabilization storage and context plumbing, plus DualMode lowering with a directional movement case. Consume Composed lowering for ADXR. Expose the ATR and TRANGE kernels for later range consumers. |
| [#12](https://github.com/ankitgoyalio/ta-lib-swift/issues/12) | #7 | Own moving-average enum and kernel dispatch, Dispatch and PeriodBank lowering, and the shared MA seams used by later slices. Use the DualMode lowering for HMA and TRIMA. Verify MA's 14 callee arms and identity, and MAVP with changing per-bar periods. |
| [#13](https://github.com/ankitgoyalio/ta-lib-swift/issues/13) | #9–#12 | Reuse MA, statistical and range kernels. Exercise BBANDS composition and Ichimoku's named results and Display Shift behavior. |
| [#14](https://github.com/ankitgoyalio/ta-lib-swift/issues/14) | #13 | Reuse extrema, MA, and composition for the stochastic family and SQZMOM. Deliver RSI for later compositions and verify flat-series behavior. |
| [#15](https://github.com/ankitgoyalio/ta-lib-swift/issues/15) | #14 | Reuse RSI for CRSI and MA/EMA kernels for MACD variants. Check DPO Display Shift with unchanged result alignment. |
| [#16](https://github.com/ankitgoyalio/ta-lib-swift/issues/16) | #13 | Reuse band and statistical components for BBW and PERCENTB and verify options and alignment. |
| [#17](https://github.com/ankitgoyalio/ta-lib-swift/issues/17) | #12 | Reuse MA dispatch and DualMode lowering for volume compositions and EFI. Exercise volume-bundle alignment, zero volume where specified, and PVO options. |
| [#18](https://github.com/ankitgoyalio/ta-lib-swift/issues/18) | #7 | Own common Hilbert and filter lowering, including circular state, warm-up, and applicable tolerance fixtures. Coordinate shared filter helpers with #13 and shared stabilization with #11. |
| [#19](https://github.com/ankitgoyalio/ta-lib-swift/issues/19) | #7 | Own the shared candle settings types and defaults and candle expression, derived-ring and lag lowering. Land the shared candle changes for #20 early. |
| [#20](https://github.com/ankitgoyalio/ta-lib-swift/issues/20) | #7 | Reuse the candle settings and lowering from #19. Exercise stateful patterns such as CDLHIKKAKE and CDLHIKKAKEMOD. |
| [#21](https://github.com/ankitgoyalio/ta-lib-swift/issues/21) | #8, #15–#20 | Own whole-catalog reconciliation, complete release verification, and performance measurements. |

Before writing a new shared helper, check for the reference callee and its owner. If a dependent slice starts before a shared change has landed, build its independent vertical cases first and merge the owner's focused commit before completing the dependent cases. When merging slices, keep both manifests, regenerate the catalog and harness indexes from their union, and run generation check, public tests, and the combined selected comparisons. Use the authoritative generator to resolve generated-file conflicts. A change to shared lowering that touches earlier functions regenerates and re-verifies those functions in the same commit.

## Canonical function assignments

The 237 identifiers below match the pinned `ta_func_api.xml` exactly once. Ticket assignments include functions deliberately grouped with earlier dependencies, such as ATR and NATR in #11.

- #3 (1) — SMA
- #4 (1) — EMA
- #5 (1) — MACD
- #6 (1) — CDLDOJI
- #9 (33) — ACOS, ADD, ASIN, ATAN, AVGDEV, AVGPRICE, CEIL, COS, COSH, CUMSUM, DIV, EXP, FLOOR, HA, LN, LOG10, MAX, MAXINDEX, MEDPRICE, MIN, MININDEX, MINMAX, MINMAXINDEX, MULT, SIN, SINH, SQRT, SUB, SUM, TAN, TANH, TYPPRICE, WCLPRICE
- #10 (13) — BETA, CORREL, KURTOSIS, LINEARREG, LINEARREG_ANGLE, LINEARREG_INTERCEPT, LINEARREG_SLOPE, MEDIAN, PERCENTILE, PERCENTRANK, STDDEV, TSF, VAR
- #11 (14) — ADX, ADXR, ATR, DX, MINUS_DI, MINUS_DM, NATR, PLUS_DI, PLUS_DM, ROC, ROCP, ROCR, ROCR100, TRANGE
- #12 (14) — ALMA, DEMA, HMA, KAMA, MA, MAMA, MAVP, RMA, T3, TEMA, TRIMA, VIDYA, WMA, ZLEMA
- #13 (18) — ACCBANDS, BBANDS, CKSP, DONCHIAN, FRAMA, HT_TRENDLINE, ICHIMOKU, KC, MCGD, MIDPOINT, MIDPRICE, SAR, SAREXT, SUPERTREND, SWAK_BUTTER, SWAK_GAUSS, VWMA, ZIGZAG
- #14 (19) — PPO, PSO, QSTICK, RSI, SI, SMI, SQZMOM, STC, STOCH, STOCHF, STOCHRSI, TRIX, TSI, ULTOSC, VHF, VORTEX, WAD, WAVETREND, WILLR
- #15 (32) — AC, AO, APO, AROON, AROONOSC, ASI, BOP, CCI, CG, CHOP, CHOPTR, CMO, CMOU, COPPOCK, CRSI, CTI, DOSC, DPO, ER, ERI, FISHER, FOSC, FRACTAL, IBS, IMI, KDJ, KST, KSTEXT, MACDEXT, MACDFIX, MFI, MOM
- #16 (8) — ADR, BBW, CVI, MASSI, PERCENTB, ROGERSSATCHELL, RVI, RVIR
- #17 (14) — AD, ADOSC, CMF, EFI, EMV, KVO, MARKETFI, NVI, OBV, PVI, PVO, PVT, RVOL, VWAP
- #18 (8) — HT_DCPERIOD, HT_DCPHASE, HT_PHASOR, HT_SINE, HT_TRENDMODE, SWAK_2PHP, SWAK_BP, SWAK_HP
- #19 (24) — CDL2CROWS, CDL3BLACKCROWS, CDL3INSIDE, CDL3LINESTRIKE, CDL3OUTSIDE, CDL3STARSINSOUTH, CDL3WHITESOLDIERS, CDLABANDONEDBABY, CDLADVANCEBLOCK, CDLBELTHOLD, CDLBREAKAWAY, CDLCLOSINGMARUBOZU, CDLCONCEALBABYSWALL, CDLCOUNTERATTACK, CDLDARKCLOUDCOVER, CDLDOJISTAR, CDLDRAGONFLYDOJI, CDLENGULFING, CDLEVENINGDOJISTAR, CDLEVENINGSTAR, CDLGAPSIDESIDEWHITE, CDLGRAVESTONEDOJI, CDLHAMMER, CDLHANGINGMAN
- #20 (36) — CDLHARAMI, CDLHARAMICROSS, CDLHIGHWAVE, CDLHIKKAKE, CDLHIKKAKEMOD, CDLHOMINGPIGEON, CDLIDENTICAL3CROWS, CDLINNECK, CDLINVERTEDHAMMER, CDLKICKING, CDLKICKINGBYLENGTH, CDLLADDERBOTTOM, CDLLONGLEGGEDDOJI, CDLLONGLINE, CDLMARUBOZU, CDLMATCHINGLOW, CDLMATHOLD, CDLMORNINGDOJISTAR, CDLMORNINGSTAR, CDLONNECK, CDLPIERCING, CDLRICKSHAWMAN, CDLRISEFALL3METHODS, CDLSEPARATINGLINES, CDLSHOOTINGSTAR, CDLSHORTLINE, CDLSPINNINGTOP, CDLSTALLEDPATTERN, CDLSTICKSANDWICH, CDLTAKURI, CDLTASUKIGAP, CDLTHRUSTING, CDLTRISTAR, CDLUNIQUE3RIVER, CDLUPSIDEGAP2CROWS, CDLXSIDEGAP3METHODS
