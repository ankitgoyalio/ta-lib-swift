# Prototype a Swift backend for TA-Lib code generation

Prototype a Swift backend for the pinned TA-Lib generator so the port can reuse upstream's function definitions, metadata, and streaming analysis across the full catalog. Prove batch and streaming parity with upstream tests on a rolling-window calculation, a recursive calculation, a multi-output calculation, and a candlestick pattern before choosing how to scale. Check in the generated Swift so downstream builds need only SwiftPM.
