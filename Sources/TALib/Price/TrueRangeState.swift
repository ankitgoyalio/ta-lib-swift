// Pinned TRANGE compares high-low, then the two gaps from the previous close.
struct TrueRangeState: Sendable {
    private var previousClose: Double?

    static func value(high: Double, low: Double, previousClose: Double) -> Double {
        var range = high - low
        let highGap = abs(previousClose - high)
        if highGap > range { range = highGap }
        let lowGap = abs(previousClose - low)
        if lowGap > range { range = lowGap }
        return range
    }

    func peek(high: Double, low: Double) -> Double? {
        guard let previousClose else { return nil }
        return Self.value(high: high, low: low, previousClose: previousClose)
    }

    mutating func update(high: Double, low: Double, close: Double) -> Double? {
        let range = peek(high: high, low: low)
        previousClose = close
        return range
    }
}
