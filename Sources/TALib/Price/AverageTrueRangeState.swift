// Pinned ATR and NATR seed with the mean of the first period's true
// ranges. Subsequent observations fuse beta * previous with alpha * range.
struct AverageTrueRangeState: Sendable {
    private var ranges = TrueRangeState()
    private var average = 0.0
    private let period: Int
    private let alpha: Double
    private let beta: Double

    init(period: Int) {
        self.period = period
        beta = Double(period - 1) / Double(period)
        alpha = 1 - beta
    }

    private func smoothed(_ range: Double) -> Double {
        (alpha * range).addingProduct(beta, average)
    }

    func peek(high: Double, low: Double) -> Double {
        smoothed(ranges.peek(high: high, low: low)!)
    }

    mutating func update(high: Double, low: Double, close: Double, index: Int) -> Double? {
        guard let range = ranges.update(high: high, low: low, close: close) else { return nil }
        if index <= period {
            average += range
            if index < period { return nil }
            average /= Double(period)
        } else {
            average = smoothed(range)
        }
        return average
    }

    static func batch(
        high: [Double], low: [Double], close: [Double], period: Int, lookback: Int,
        range: ClosedRange<Int>, output: (Double, Int) -> Double
    ) -> [Double] {
        var state = Self(period: period)
        let seed = range.lowerBound - lookback
        var values: [Double] = []
        values.reserveCapacity(range.count)
        for index in seed...range.upperBound {
            let average = state.update(high: high[index], low: low[index], close: close[index], index: index - seed)
            if index >= range.lowerBound, let average {
                values.append(output(average, index))
            }
        }
        return values
    }
}
