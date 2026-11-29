// Pinned sliding high/low scan: retain the latest tie while the candidate
// survives and the earliest tie when rescanning the window.
struct PriceExtrema: Sendable {
    struct Bounds: Sendable {
        let high: Double
        let low: Double

        var midpoint: Double { (high + low) / 2 }
    }

    private var highest: RollingExtrema
    private var lowest: RollingExtrema

    init(period: Int, firstIndex: Int = 0) {
        highest = RollingExtrema(
            period: period, firstIndex: firstIndex,
            minimum: false, maximum: true, newestOnRescan: false
        )
        lowest = RollingExtrema(
            period: period, firstIndex: firstIndex,
            minimum: true, maximum: false, newestOnRescan: false
        )
    }

    func peek(high: Double, low: Double, index: Int) -> Bounds {
        Bounds(high: highest.peek(high, index: index).max!.value,
               low: lowest.peek(low, index: index).min!.value)
    }

    mutating func update(high: Double, low: Double, index: Int) -> Bounds? {
        let upper = highest.update(high, index: index)
        let lower = lowest.update(low, index: index)
        guard let upper, let lower else { return nil }
        return Bounds(high: upper.max!.value, low: lower.min!.value)
    }

    // MIDPRICE Batch selects the block-scan body with distinct tie handling.
    static func midpointBatch(
        high: [Double], low: [Double], period: Int, range: ClosedRange<Int>
    ) -> [Double] {
        let upper = RollingExtrema.Direction.maximum.batch(high, period: period, range: range)
        let lower = RollingExtrema.Direction.minimum.batch(low, period: period, range: range)
        return zip(upper, lower).map { Bounds(high: $0, low: $1).midpoint }
    }
}
