protocol MovingAverageKernel: Sendable {
    mutating func update(inReal: Double, index: Int) -> Double?
    func peek(inReal: Double, index: Int) -> Double
    mutating func update(inReal: Double, index: Int, tape: RollingWindow<Double>?) -> Double?
    func peek(inReal: Double, index: Int, tape: RollingWindow<Double>?) -> Double
}

protocol TapeBackedAverage: MovingAverageKernel {}

extension TapeBackedAverage {
    mutating func update(inReal: Double, index: Int) -> Double? { update(inReal: inReal, index: index, tape: nil) }
    func peek(inReal: Double, index: Int) -> Double { peek(inReal: inReal, index: index, tape: nil) }
}

// A bank slot keeps its own cursor but borrows the bank's common price tape
// for reads. Individual averages and derived windows keep their own storage.
struct AveragePriceWindow: Sendable {
    let capacity: Int
    private(set) var count = 0
    private var local: RollingWindow<Double>?

    init(capacity: Int, sharesPrices: Bool) {
        self.capacity = capacity
        if !sharesPrices { local = RollingWindow(capacity: capacity) }
    }

    subscript(index: Int, tape: RollingWindow<Double>?) -> Double {
        if let tape { return tape[tape.count - count + index] }
        return local![index]
    }

    mutating func append(_ price: Double) {
        local?.append(price)
        if count < capacity { count += 1 }
    }
}

extension MovingAverageKernel {
    mutating func update(inReal: Double, index: Int, tape: RollingWindow<Double>?) -> Double? {
        update(inReal: inReal, index: index)
    }

    func peek(inReal: Double, index: Int, tape: RollingWindow<Double>?) -> Double {
        peek(inReal: inReal, index: index)
    }

    mutating func replay(_ prices: [Double], range: ClosedRange<Int>, lookback: Int) -> [Double] {
        let seed = range.lowerBound - lookback
        var values: [Double] = []
        values.reserveCapacity(range.count)
        for index in seed...range.upperBound {
            let value = update(inReal: prices[index], index: index - seed)
            if index >= range.lowerBound { values.append(value!) }
        }
        return values
    }
}

struct IdentityAverage: MovingAverageKernel {
    mutating func update(inReal: Double, index: Int) -> Double? { inReal }
    func peek(inReal: Double, index: Int) -> Double { inReal }
}

// The MA arm never reaches either child with period one.
struct SMAKernel: TapeBackedAverage {
    private let period: Int
    private var history: AveragePriceWindow
    private var total = 0.0

    init(context: CalculationContext, optInTimePeriod: Int, sharesPrices: Bool = false) {
        period = optInTimePeriod
        history = AveragePriceWindow(capacity: period - 1, sharesPrices: sharesPrices)
    }

    static func batch(context: CalculationContext, inReal: [Double], optInTimePeriod: Int, range: ClosedRange<Int>) -> [Double] {
        var kernel = Self(context: context, optInTimePeriod: optInTimePeriod)
        return kernel.replay(inReal, range: range, lookback: optInTimePeriod - 1)
    }

    mutating func update(inReal: Double, index: Int, tape: RollingWindow<Double>?) -> Double? {
        total += inReal
        let result = total / Double(period)
        if index >= period - 1 {
            total -= period == 1 ? inReal : history[0, tape]
        }
        history.append(inReal)
        return index >= period - 1 ? result : nil
    }

    func peek(inReal: Double, index: Int, tape: RollingWindow<Double>?) -> Double { (total + inReal) / Double(period) }
}

struct EMAKernel: MovingAverageKernel {
    private var stage: SeededEMA
    private let lookback: Int

    // Inlined EMA recurrences can keep evaluating the fused step at period one.
    init(context: CalculationContext, optInTimePeriod: Int, periodOneUsesIdentity: Bool = true) {
        lookback = context.resolvedEMALookback(optInTimePeriod)
        stage = SeededEMA(period: optInTimePeriod, periodOneUsesIdentity: periodOneUsesIdentity)
    }

    static func batch(
        context: CalculationContext, inReal: [Double], optInTimePeriod: Int,
        range: ClosedRange<Int>, periodOneUsesIdentity: Bool = true
    ) -> [Double] {
        var kernel = Self(context: context, optInTimePeriod: optInTimePeriod,
                          periodOneUsesIdentity: periodOneUsesIdentity)
        return kernel.replay(inReal, range: range, lookback: kernel.lookback)
    }

    mutating func update(inReal: Double, index: Int) -> Double? {
        let value = stage.update(inReal)
        return index >= lookback ? value : nil
    }

    func peek(inReal: Double, index: Int) -> Double { stage.next(inReal) }
}

// Each stage sums its first period observations before running EMA's pinned
// coefficient normalization and fused recurrence.
struct SeededEMA: Sendable {
    private var state: EMAState
    private var remaining: Int

    init(period: Int, periodOneUsesIdentity: Bool = true) {
        state = EMAState(period: period, periodOneUsesIdentity: periodOneUsesIdentity)
        remaining = period
    }

    func next(_ input: Double) -> Double { state.next(input) }

    mutating func update(_ input: Double) -> Double? {
        if remaining == 0 { return state.advance(input) }
        remaining -= 1
        state.value += input
        if remaining != 0 { return nil }
        state.value /= Double(state.period)
        return state.value
    }
}

// The next stage starts on the output bar of its predecessor, after that
// predecessor's own stabilization.
struct EMACascade: Sendable {
    private let lag: Int
    private let triple: Bool
    private var first: SeededEMA
    private var second: SeededEMA
    private var third: SeededEMA

    init(period: Int, lag: Int, triple: Bool) {
        self.lag = lag
        self.triple = triple
        first = SeededEMA(period: period)
        second = SeededEMA(period: period)
        third = SeededEMA(period: period)
    }

    func peek(_ input: Double) -> Double {
        let a = first.next(input)
        let b = second.next(a)
        return triple ? third.next(b) + (3 * a - 3 * b) : 2 * a - b
    }

    mutating func update(_ input: Double, index: Int) -> Double? {
        guard let a = first.update(input), index >= lag,
              let b = second.update(a) else { return nil }
        if triple {
            guard index >= 2 * lag, let c = third.update(b) else { return nil }
            return index >= 3 * lag ? c + (3 * a - 3 * b) : nil
        }
        return index >= 2 * lag ? 2 * a - b : nil
    }
}
