// TSI and SMI smooth numerator and denominator independently using the same
// two staggers. Their producers and denominator tests differ.
struct DoubleSmoothedRatio: Sendable {
    private var firstNumerator: EMAKernel
    private var firstDenominator: EMAKernel
    private var secondNumerator: EMAKernel
    private var secondDenominator: EMAKernel
    private let lag: Int

    init(context: CalculationContext, first: Int, second: Int) {
        firstNumerator = EMAKernel(context: context, optInTimePeriod: first)
        firstDenominator = EMAKernel(context: context, optInTimePeriod: first)
        secondNumerator = EMAKernel(context: context, optInTimePeriod: second)
        secondDenominator = EMAKernel(context: context, optInTimePeriod: second)
        lag = context.resolvedEMALookback(first)
    }

    func peek(_ numerator: Double, _ denominator: Double, index: Int) -> (Double, Double) {
        let num = firstNumerator.peek(inReal: numerator, index: index)
        let den = firstDenominator.peek(inReal: denominator, index: index)
        return (secondNumerator.peek(inReal: num, index: index - lag),
                secondDenominator.peek(inReal: den, index: index - lag))
    }

    mutating func update(_ numerator: Double, _ denominator: Double, index: Int) -> (Double, Double)? {
        let firstNum = firstNumerator.update(inReal: numerator, index: index)
        let firstDen = firstDenominator.update(inReal: denominator, index: index)
        guard let firstNum, let firstDen else { return nil }
        let secondNum = secondNumerator.update(inReal: firstNum, index: index - lag)
        let secondDen = secondDenominator.update(inReal: firstDen, index: index - lag)
        guard let secondNum, let secondDen else { return nil }
        return (secondNum, secondDen)
    }
}
