# ta-lib-swift

The full 237-function TA-Lib v0.8.3 catalog in native Swift for iOS 16 or
later and macOS 13 or later on Apple silicon. The SwiftPM package provides
typed Batch and Streaming Calculations, immutable calculation settings, and
runtime discovery and invocation by upstream identifier. It builds without
linking the C library.

## Installation

The package requires Swift 6.0 or later. To install the first release once
`v0.1.0` is available, add this dependency to `Package.swift`.

```swift
.package(url: "https://github.com/ankitgoyalio/ta-lib-swift.git", exact: "0.1.0")
```

Add `.product(name: "TALib", package: "ta-lib-swift")` to your target's
dependencies. In Xcode, add the same repository under **File → Add Package
Dependencies** and choose the `TALib` product.

## First calculation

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
comparison with the pinned TA-Lib reference. See the [release verification
record](docs/design/release-verification.md) for platform and parity evidence.
