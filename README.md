# ta-lib-swift

Technical analysis library with native Swift batch and streaming calculations
for iOS 16 or later and macOS 13 or later on Apple silicon. The current prototype implements the simple
moving average (SMA).

```swift
import TALib

let context = CalculationContext.default
let batch = try context.sma([1, 2, 3, 4], period: 3)
// batch.outputOffset == 2, batch.values == [2, 3]

var stream = try context.openSMA(history: [1, 2, 3], period: 3)
let preview = try stream.peek(5)
let latest = try stream.update(4)
```

See [development tools](Tools/README.md) for reproducible generation and
comparison with the pinned TA-Lib reference.
