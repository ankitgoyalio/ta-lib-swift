extension CalculationContext {
    public func smaLookback(period: Int = 30) throws -> Int {
        try Validation.integer(period, named: "optInTimePeriod", in: 1...100000) - 1
    }

    public func sma(
        _ input: [Double],
        period: Int = 30,
        range: ClosedRange<Int>? = nil
    ) throws -> BatchResult<[Double]> {
        let lookback = try smaLookback(period: period)
        let range = try Validation.batchRange(range, inputCount: input.count)
        try Validation.finite(input, series: "inReal")
        guard let range else { return BatchResult(outputOffset: nil, values: []) }
        let start = max(range.lowerBound, lookback)
        guard start <= range.upperBound else {
            return BatchResult(outputOffset: nil, values: [])
        }

        var values: [Double] = []
        values.reserveCapacity(range.upperBound - start + 1)
        _ = runSMA(input, period: period, start: start, end: range.upperBound) {
            values.append($0)
        }
        return BatchResult(outputOffset: start, values: values)
    }

    /// Open at the last observation, processing the supplied history in batch order.
    public func openSMA(history: [Double], period: Int = 30) throws -> SMAStream {
        let lookback = try smaLookback(period: period)
        try Validation.finite(history, series: "inReal")
        try Validation.history(count: history.count, lookback: lookback)
        var value = 0.0
        let total = runSMA(history, period: period, start: lookback, end: history.count - 1) {
            value = $0
        }
        return SMAStream(
            period: period, periodTotal: total, ring: Array(history.suffix(lookback)),
            nextIndex: history.count, value: value
        )
    }
}

private func runSMA(
    _ input: [Double], period: Int, start: Int, end: Int, emit: (Double) -> Void
) -> Double {
    let lookback = period - 1
    var periodTotal = 0.0
    var trailingIndex = start - lookback
    for index in trailingIndex..<start {
        periodTotal += input[index]
    }
    for index in start...end {
        periodTotal += input[index]
        let total = periodTotal
        periodTotal -= input[trailingIndex]
        trailingIndex += 1
        emit(total / Double(period))
    }
    return periodTotal
}

/// A simple moving average over closed observations. Copies advance independently.
public struct SMAStream: Sendable {
    private let period: Int
    private var periodTotal: Double
    private var ring: [Double]
    private var ringIndex = 0
    private var nextIndex: Int

    /// The result for the last committed observation.
    public private(set) var value: Double

    fileprivate init(period: Int, periodTotal: Double, ring: [Double], nextIndex: Int, value: Double) {
        self.period = period
        self.periodTotal = periodTotal
        self.ring = ring
        self.nextIndex = nextIndex
        self.value = value
    }

    /// Evaluate a forming observation without advancing the calculation.
    public func peek(_ observation: Double) throws -> Double {
        try Validation.finite(observation, series: "inReal", index: nextIndex)
        return (periodTotal + observation) / Double(period)
    }

    /// Commit a closed observation and return its result.
    @discardableResult
    public mutating func update(_ observation: Double) throws -> Double {
        try Validation.finite(observation, series: "inReal", index: nextIndex)
        periodTotal += observation
        value = periodTotal / Double(period)
        if ring.isEmpty {
            periodTotal -= observation
        } else {
            periodTotal -= ring[ringIndex]
            ring[ringIndex] = observation
            ringIndex += 1
            if ringIndex == ring.count { ringIndex = 0 }
        }
        nextIndex += 1
        return value
    }
}
