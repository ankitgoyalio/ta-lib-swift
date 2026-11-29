// Pinned ADX and DX first sum period-minus-one movements and true ranges.
// The later bars decay each sum before adding the new movement or range.
struct DirectionalTotals: Sendable {
    private var previousHigh = 0.0
    private var previousLow = 0.0
    private var ranges = TrueRangeState()
    private var plus = 0.0
    private var minus = 0.0
    private var totalRange = 0.0
    private let inversePeriod: Double

    init(period: Int) {
        inversePeriod = 1 / Double(period)
    }

    mutating func update(high: Double, low: Double, close: Double, seed: Bool) {
        let diffPlus = high - previousHigh
        let diffMinus = previousLow - low
        previousHigh = high
        previousLow = low
        guard let range = ranges.update(high: high, low: low, close: close) else { return }

        if !seed {
            plus -= plus * inversePeriod
            minus -= minus * inversePeriod
            totalRange -= totalRange * inversePeriod
        }
        let positive = diffPlus - diffMinus > 0 ? diffPlus : 0
        let negative = diffMinus - diffPlus > 0 ? diffMinus : 0
        plus += diffPlus > 0 ? positive : 0
        minus += diffMinus > 0 ? negative : 0
        totalRange += range
    }

    var index: Double? {
        guard totalRange > 0 else { return nil }
        let negative = 100 * (minus / totalRange)
        let positive = 100 * (plus / totalRange)
        let sum = negative + positive
        if -1e-14 < sum && sum < 1e-14 { return nil }
        return 100 * (abs(negative - positive) / sum)
    }
}
