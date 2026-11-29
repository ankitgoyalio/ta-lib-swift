// WMA and HMA retain the weighted and unweighted totals. Both rescan the
// current window every eight periods to re-anchor the running totals.
struct WeightedAverage: Sendable {
    private let period: Int
    private let divisor: Double
    private var history: AveragePriceWindow
    private var sum = 0.0
    private var weighted = 0.0
    private var outgoing = 0.0
    private var untilReseed: Int

    init(period: Int, sharesPrices: Bool = false) {
        self.period = period
        divisor = Double(period) * Double(period + 1) / 2
        history = AveragePriceWindow(capacity: period - 1, sharesPrices: sharesPrices)
        untilReseed = 8 * period
    }

    private func totals(_ input: Double, tape: RollingWindow<Double>?) -> (sum: Double, weighted: Double) {
        if untilReseed == 1 {
            var sum = 0.0
            var weighted = 0.0
            for i in 0..<(period - 1) {
                let price = history[i, tape]
                sum += price
                weighted += price * Double(i + 1)
            }
            return (sum + input, weighted + input * Double(period))
        }
        return ((sum + input) - outgoing, weighted + input * Double(period))
    }

    func peek(_ input: Double, tape: RollingWindow<Double>? = nil) -> Double {
        period == 1 ? input : totals(input, tape: tape).weighted / divisor
    }

    mutating func update(_ input: Double, tape: RollingWindow<Double>? = nil) -> Double? {
        if period == 1 { return input }
        if history.count < period - 1 {
            sum += input
            weighted += input * Double(history.count + 1)
            history.append(input)
            return nil
        }
        let next = totals(input, tape: tape)
        untilReseed = untilReseed == 1 ? 8 * period : untilReseed - 1
        outgoing = history[0, tape]
        history.append(input)
        sum = next.sum
        weighted = next.weighted - sum
        return next.weighted / divisor
    }
}
