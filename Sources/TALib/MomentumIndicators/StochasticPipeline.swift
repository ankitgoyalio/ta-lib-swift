// The pinned stochastic producer scans high/low over the Fast-K window.
// Each smoothing child receives local indices beginning with its first input.
struct StochasticPipeline: Sendable {
    private var extrema: PriceExtrema
    private let extremaLookback: Int
    private let firstLookback: Int
    private var first: MAKernel
    private var second: MAKernel

    init(context: CalculationContext, fastPeriod: Int, kPeriod: Int = 1, kType: MovingAverageType = .sma,
         dPeriod: Int, dType: MovingAverageType) {
        extrema = PriceExtrema(period: fastPeriod)
        extremaLookback = fastPeriod - 1
        firstLookback = context.resolvedMALookback(kPeriod, kType)
        first = MAKernel(context: context, optInTimePeriod: kPeriod, optInMAType: kType)
        second = MAKernel(context: context, optInTimePeriod: dPeriod, optInMAType: dType)
    }

    mutating func update(high: Double, low: Double, close: Double, index: Int) -> (k: Double, d: Double)? {
        guard let bounds = extrema.update(high: high, low: low, index: index) else { return nil }
        let kIndex = index - extremaLookback
        guard let k = first.update(inReal: Self.fastK(close: close, bounds: bounds), index: kIndex),
              let d = second.update(inReal: k, index: kIndex - firstLookback) else { return nil }
        return (k, d)
    }

    func peek(high: Double, low: Double, close: Double, index: Int) -> (k: Double, d: Double) {
        let bounds = extrema.peek(high: high, low: low, index: index)
        let kIndex = index - extremaLookback
        let k = first.peek(inReal: Self.fastK(close: close, bounds: bounds), index: kIndex)
        return (k, second.peek(inReal: k, index: kIndex - firstLookback))
    }

    private static func fastK(close: Double, bounds: PriceExtrema.Bounds) -> Double {
        let width = bounds.high - bounds.low
        if abs(width) <= 1e-14 * (abs(bounds.high) + abs(bounds.low)) { return 0 }
        return ((close - bounds.low) / width) * 100
    }
}
