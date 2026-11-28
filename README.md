# ta-lib-swift

The full 237-function TA-Lib v0.8.3 catalog in native Swift for iOS 16 or
later and macOS 13 or later on Apple silicon. The SwiftPM package provides
typed Batch and Streaming Calculations, immutable calculation settings, and
runtime discovery and invocation by upstream identifier. It builds without
linking the C library.

```swift
import TALib

let context = CalculationContext.default
let batch = try context.sma([1, 2, 3, 4], period: 3)
// batch.outputOffset == 2, batch.values == [2, 3]

var stream = try context.openSMA(history: [1, 2, 3], period: 3)
let preview = try stream.peek(5)
let latest = try stream.update(4)

let lookback = try context.lookback("DPO", parameters: ["optInTimePeriod": .integer(10)])
let shift = try context.displayShift("DPO", output: "outReal", parameters: ["optInTimePeriod": .integer(10)])
```

See [development tools](Tools/README.md) for reproducible generation and
comparison with the pinned TA-Lib reference.
