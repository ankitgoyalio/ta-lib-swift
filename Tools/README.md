# TA-Lib development tools

The native SwiftPM product is `TALib`. SwiftPM compiles the checked-in source for
macOS 13 or later on Apple silicon and for iOS 16 or later. The reference checkout, Rust generator and C tools
are used during development. See [upstream license](../LICENSE-TA-Lib) for
the TA-Lib definitions and code used by the generator.

## Generate Swift

Run these commands from the package root. Generation uses Rust and Cargo (see
`rust-toolchain.toml` in the reference checkout).

```sh
git clone --depth 1 --branch v0.8.3 https://github.com/TA-Lib/ta-lib.git .build/upstream
Tools/generate-swift.sh
Tools/generate-swift.sh .build/upstream --check
swift test
```

`Tools/upstream-revision` pins the exact commit. The generator runs as an
out-of-tree example of the upstream `ta_codegen` crate. It reuses the upstream
YAML and C parsers and streaming analysis, then lowers the batch and streaming
statements into Swift. The backend lowers SMA's rolling sum and EMA's
recursive state, including the fused step and automatic stabilization rules.
It rejects unsupported IR.

To extend the prototype, add a function emitter and template under
`Tools/Codegen`. Keep generated functions in individual files under
`Sources/TALib/Generated`. Typed methods extend `CalculationContext` and use
`Validation` for common argument checks. Register each function's metadata and
dynamic adapter in `FunctionCatalog`. Dynamic batch adapters call the typed
method so both surfaces share validation and calculation.

## Compare with upstream

On Apple silicon macOS, install CMake and use an Xcode Swift toolchain.

```sh
Tools/compare-upstream.sh
```

The script builds a development-only copy of the pinned C driver with a Swift
entry in its cross-language server table. It compares batch output offsets,
counts, values and return codes against C. The verifier sends the upstream
streaming corpus to Swift and compares Open, Update, Peek and OpenAndFill
through public APIs against a C sidecar using the pinned corpus generator and
reference stream. Both transports preserve floating-point bits.

The Swift comparison covers SMA and EMA. EMA checks both fixed and automatic
stabilization, range-specific seeding, and insufficient warm-up history.
C buffer capacity, alternate
single-precision APIs and probes for functions outside this slice are skipped
by the development adapter. The patch is applied to the build copy.

Run the pinned reference's own C regression suite from its build directory.

```sh
cmake -S .build/upstream -B .build/upstream-c -DCMAKE_BUILD_TYPE=Release
cmake --build .build/upstream-c --target ta_regtest --parallel
cd .build/upstream-c/bin
./ta_regtest --seed=42
```
