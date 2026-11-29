/// Latest fifty prices in the order the pinned Hilbert scans consume them.
struct HilbertPriceHistory: Sendable {
    private var values = Array(repeating: 0.0, count: 50)
    private var next = 0

    mutating func push(_ value: Double) {
        values[next] = value
        next = (next + 1) % values.count
    }

    subscript(lag lag: Int) -> Double {
        values[(next + values.count - 1 - lag) % values.count]
    }
}

/// The Hilbert trendline smooths the cycle-length average of the raw prices.
struct HilbertTrendline: Sendable {
    private var prices = HilbertPriceHistory()
    private var averageLag = (newest: 0.0, middle: 0.0, oldest: 0.0)

    mutating func push(price: Double) {
        prices.push(price)
    }

    mutating func update(period: Int) -> Double {
        var average = 0.0
        for lag in 0..<period {
            average += prices[lag: lag]
        }
        if period > 0 { average /= Double(period) }
        let weighted = (3 * averageLag.newest).addingProduct(4, average)
            .addingProduct(2, averageLag.middle)
        let trendline = (weighted + averageLag.oldest) / 10
        averageLag = (average, averageLag.newest, averageLag.middle)
        return trendline
    }
}
