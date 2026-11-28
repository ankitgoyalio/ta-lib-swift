// Each pinned ROC-family T2 Loop uses exactly one period-lagged sample.
protocol RateOfChangeFormula: Sendable {
    static func evaluate(_ current: Double, _ previous: Double) -> Double
}

struct RateOfChangeKernel<Formula: RateOfChangeFormula>: Sendable {
    private var history: RollingWindow<Double>

    init(context: CalculationContext, optInTimePeriod: Int) {
        history = RollingWindow(capacity: optInTimePeriod)
    }

    static func batch(
        context: CalculationContext, inReal: [Double], optInTimePeriod: Int, range: ClosedRange<Int>
    ) -> [Double] {
        range.map { index in
            evaluate(inReal[index], inReal[index - optInTimePeriod])
        }
    }

    func peek(inReal: Double, index: Int) -> Double {
        Self.evaluate(inReal, history[0])
    }

    mutating func update(inReal: Double, index: Int) -> Double? {
        let value = history.count == history.capacity ? peek(inReal: inReal, index: index) : nil
        history.append(inReal)
        return value
    }

    private static func evaluate(_ current: Double, _ previous: Double) -> Double {
        previous == 0 ? 0 : Formula.evaluate(current, previous)
    }
}
