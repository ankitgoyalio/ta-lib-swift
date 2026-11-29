// SAR and SAREXT share the pinned bootstrap and reversal/clamping order.
// SAREXT adds direction-specific acceleration, a signed output and an offset.
struct ParabolicStop: Sendable {
    struct Acceleration: Sendable {
        let initial: Double
        let step: Double
        let maximum: Double

        init(initial: Double, step: Double, maximum: Double) {
            self.initial = initial > maximum ? maximum : initial
            self.step = step > maximum ? maximum : step
            self.maximum = maximum
        }
    }

    let long: Acceleration
    let short: Acceleration
    private let startValue: Double
    private let reversalOffset: Double
    private let signed: Bool

    private var isLong = true
    private var previousHigh = 0.0
    private var previousLow = 0.0
    private var stop = 0.0
    private var extreme = 0.0
    private var acceleration = 0.0

    init(long: Acceleration, short: Acceleration, startValue: Double = 0,
         reversalOffset: Double = 0, signed: Bool = false) {
        self.long = long
        self.short = short
        self.startValue = startValue
        self.reversalOffset = reversalOffset
        self.signed = signed
    }

    private func clamped(_ value: Double, high: Double, low: Double) -> Double {
        if isLong {
            let prior = value > previousLow ? previousLow : value
            return prior > low ? low : prior
        }
        let prior = value < previousHigh ? previousHigh : value
        return prior < high ? high : prior
    }

    mutating func update(high: Double, low: Double, index: Int) -> Double? {
        if index == 0 {
            previousHigh = high
            previousLow = low
            return nil
        }
        if index == 1 {
            let down = previousLow - low
            let up = high - previousHigh
            isLong = startValue == 0 ? !(down > 0 && down > up) : startValue > 0
            stop = startValue == 0 ? (isLong ? previousLow : previousHigh) : abs(startValue)
            extreme = isLong ? high : low
            acceleration = isLong ? long.initial : short.initial
            previousHigh = high
            previousLow = low
        }

        let crossed = isLong ? low <= stop : high >= stop
        if crossed {
            isLong.toggle()
            stop = clamped(extreme, high: high, low: low)
            if reversalOffset != 0 {
                let change = stop * reversalOffset
                stop = isLong ? stop - change : stop + change
            }
            extreme = isLong ? high : low
            acceleration = isLong ? long.initial : short.initial
        } else {
            let extends = isLong ? high > extreme : low < extreme
            if extends {
                extreme = isLong ? high : low
                let settings = isLong ? long : short
                acceleration += settings.step
                if acceleration > settings.maximum { acceleration = settings.maximum }
            }
        }

        let output = signed && !isLong ? -stop : stop
        stop = clamped(stop.addingProduct(acceleration, extreme - stop), high: high, low: low)
        previousHigh = high
        previousLow = low
        return output
    }

    func peek(high: Double, low: Double, index: Int) -> Double {
        var candidate = self
        return candidate.update(high: high, low: low, index: index)!
    }

    mutating func batch(high: [Double], low: [Double], range: ClosedRange<Int>) -> [Double] {
        let seed = range.lowerBound - 1
        _ = update(high: high[seed], low: low[seed], index: 0)
        return range.map { update(high: high[$0], low: low[$0], index: $0 - seed)! }
    }
}
