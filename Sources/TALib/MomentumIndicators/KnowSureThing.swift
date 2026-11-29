// The four ROC legs arrive at the signal seed together, with each leg
// consuming exactly the history needed by its own smoothing average.
struct KnowSureThing: Sendable {
    private let firstLine: Int
    let lookback: Int
    private let rocPeriods: [Int]
    private var prices: RollingWindow<Double>
    private var legs: [AnchoredAverage]
    private var signal: AnchoredAverage

    init(context: CalculationContext, rocPeriods: [Int], smoothingPeriods: [Int],
         signalPeriod: Int, smoothingType: MovingAverageType?, signalType: MovingAverageType?) {
        self.rocPeriods = rocPeriods
        prices = RollingWindow(capacity: rocPeriods.max()!)
        let lags = smoothingPeriods.map { period in
            smoothingType.map { context.resolvedMALookback(period, $0) } ?? (period - 1)
        }
        let first = zip(rocPeriods, lags).map(+).max()!
        firstLine = first
        lookback = first + (signalType.map { context.resolvedMALookback(signalPeriod, $0) } ?? (signalPeriod - 1))
        legs = smoothingPeriods.map {
            AnchoredAverage(context: context, period: $0, type: smoothingType, firstOutput: first)
        }
        signal = AnchoredAverage(context: context, period: signalPeriod, type: signalType, firstOutput: lookback)
    }

    func peek(_ price: Double, index: Int) -> (line: Double, signal: Double) {
        let first = legs[0].peek(roc(price, leg: 0), index: index)
        let second = first.addingProduct(2, legs[1].peek(roc(price, leg: 1), index: index))
        let third = second.addingProduct(3, legs[2].peek(roc(price, leg: 2), index: index))
        let line = third.addingProduct(4, legs[3].peek(roc(price, leg: 3), index: index))
        return (line, signal.peek(line, index: index))
    }

    mutating func update(_ price: Double, index: Int) -> (line: Double, signal: Double)? {
        defer { prices.append(price) }
        var line = 0.0
        for leg in legs.indices where index >= rocPeriods[leg] {
            let change = roc(price, leg: leg)
            if let value = legs[leg].update(change, index: index) {
                line = leg == 0 ? value : line.addingProduct(Double(leg + 1), value)
            }
        }
        guard index >= firstLine, let average = signal.update(line, index: index) else { return nil }
        return (line, average)
    }

    private func roc(_ price: Double, leg: Int) -> Double {
        let previous = prices[prices.count - rocPeriods[leg]]
        return previous != 0 ? (price / previous - 1) * 100 : 0
    }
}
