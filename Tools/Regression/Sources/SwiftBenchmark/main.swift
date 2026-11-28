import TALib

private let bars = 262_144
private let history = 256
private let trials = 9
private let context = CalculationContext.default

// Binary fractions keep input generation identical in both executables.
private let close = (0..<bars).map { 80 + Double(($0 * 73 + ($0 / 97) * 13) % 4096) / 128 }
private let open = close.enumerated().map { $0.element + Double(($0.offset * 19) % 17 - 8) / 16 }
private let high = zip(open, close).map { max($0, $1) + 0.5 }
private let low = zip(open, close).map { min($0, $1) - 0.25 }

private struct Sample {
    let nanos: Double
    let offset: Int
    let count: Int
    let hash: UInt64
}

private func fingerprint<S: Sequence>(_ words: S, startingAt seed: UInt64 = 0) -> UInt64 where S.Element == UInt64 {
    words.reduce(seed) { ($0 ^ $1) &* 1_099_511_628_211 }
}

private func integerWords(_ value: Int) -> UInt64 { UInt64(bitPattern: Int64(value)) }

private func nanos(since begin: ContinuousClock.Instant) -> Double {
    let elapsed = begin.duration(to: .now).components
    return Double(elapsed.seconds) * 1e9 + Double(elapsed.attoseconds) * 1e-9
}

private func report(_ name: String, _ operation: String, _ sample: () throws -> Sample) rethrows {
    let expected = try sample()
    _ = try sample()
    let times = try (0..<trials).map { _ in
        let run = try sample()
        precondition(run.offset == expected.offset && run.count == expected.count && run.hash == expected.hash)
        return run.nanos / Double(operation == "batch" ? bars : bars - history)
    }.sorted()
    print(["swift", name, operation, String(expected.offset), String(expected.count), String(expected.hash, radix: 16),
           String(times[trials / 2]), String(times[0]), String(times[trials - 1])].joined(separator: "\t"))
}

private func batch<Value>(
    _ name: String, _ calculate: () throws -> BatchResult<Value>,
    summary: (Value) -> (Int, UInt64)
) rethrows {
    try report(name, "batch") {
        let begin = ContinuousClock.now
        let result = try calculate()
        let elapsed = nanos(since: begin)
        let (count, hash) = summary(result.values)
        return Sample(nanos: elapsed, offset: result.outputOffset!, count: count, hash: hash)
    }
}

private func streaming<Stream, Value>(
    _ name: String, open: () throws -> Stream, initial: (Stream) -> Value,
    update: (inout Stream, Int) throws -> Value, digest: ([Value]) -> UInt64
) rethrows {
    try report(name, "update") {
        var stream = try open()
        var results = [Value](repeating: initial(stream), count: bars - history)
        let begin = ContinuousClock.now
        for index in history..<bars {
            results[index - history] = try update(&stream, index)
        }
        let elapsed = nanos(since: begin)
        return Sample(nanos: elapsed, offset: history, count: results.count, hash: digest(results))
    }
}

try batch("SMA", { try context.sma(close, period: 30) }) {
    ($0.count, fingerprint($0.lazy.map(\.bitPattern)))
}
try streaming("SMA", open: { try context.openSMA(history: Array(close.prefix(history)), period: 30) },
              initial: \.value, update: { try $0.update(close[$1]) },
              digest: { fingerprint($0.lazy.map(\.bitPattern)) })

try batch("MACD", { try context.macd(close, fastPeriod: 12, slowPeriod: 26, signalPeriod: 9) }) { values in
    var hash: UInt64 = 0
    for series in [values.line, values.signal, values.histogram] {
        hash = fingerprint(series.lazy.map(\.bitPattern), startingAt: hash)
    }
    return (values.line.count, hash)
}
try streaming("MACD",
              open: { try context.openMACD(history: Array(close.prefix(history)), fastPeriod: 12, slowPeriod: 26, signalPeriod: 9) },
              initial: \.value, update: { try $0.update(close[$1]) }) { values in
    var hash: UInt64 = 0
    for field in [\MACDValues<Double>.line, \.signal, \.histogram] {
        hash = fingerprint(values.lazy.map { $0[keyPath: field].bitPattern }, startingAt: hash)
    }
    return hash
}

try batch("CDLDOJI", { try context.cdldoji(open: open, high: high, low: low, close: close) }) {
    ($0.count, fingerprint($0.lazy.map(integerWords)))
}
try streaming("CDLDOJI",
              open: { try context.openCDLDOJI(open: Array(open.prefix(history)), high: Array(high.prefix(history)),
                                              low: Array(low.prefix(history)), close: Array(close.prefix(history))) },
              initial: \.value, update: { stream, index in
                  try stream.update(open: open[index], high: high[index], low: low[index], close: close[index])
              }, digest: { fingerprint($0.lazy.map(integerWords)) })
