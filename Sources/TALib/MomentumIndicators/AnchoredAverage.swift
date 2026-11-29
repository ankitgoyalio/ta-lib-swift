// A composed caller chooses a common first output. Each average starts at
// that index minus its own Lookback.
struct AnchoredAverage: Sendable {
    private let seed: Int
    private var average: any MovingAverageKernel

    init(context: CalculationContext, period: Int, type: MovingAverageType?, firstOutput: Int) {
        if let type {
            seed = firstOutput - context.resolvedMALookback(period, type)
            average = MAKernel(context: context, optInTimePeriod: period, optInMAType: type)
        } else {
            seed = firstOutput - (period - 1)
            average = SMAKernel(context: context, optInTimePeriod: period)
        }
    }

    func peek(_ value: Double, index: Int) -> Double {
        average.peek(inReal: value, index: index - seed)
    }

    mutating func update(_ value: Double, index: Int) -> Double? {
        guard index >= seed else { return nil }
        return average.update(inReal: value, index: index - seed)
    }
}
