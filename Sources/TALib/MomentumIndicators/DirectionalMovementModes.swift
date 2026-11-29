import Darwin

protocol DirectionalLeg: Sendable {
    static var positive: Bool { get }
    static var usesTrueRange: Bool { get }
}

private struct DirectionalDeltas: Sendable {
    private var previous: (high: Double, low: Double)?

    func peek(high: Double, low: Double) -> (plus: Double, minus: Double)? {
        previous.map { (high - $0.high, $0.low - low) }
    }

    mutating func update(high: Double, low: Double) -> (plus: Double, minus: Double)? {
        let deltas = peek(high: high, low: low)
        previous = (high, low)
        return deltas
    }
}

// The period-one DI arm returns an unscaled ratio and ignores stabilization.
struct RawDirectionalMode<Leg: DirectionalLeg>: Sendable {
    private var deltas = DirectionalDeltas()
    private var ranges = TrueRangeState()

    init(context: CalculationContext, optInTimePeriod: Int) {}

    func peek(inHigh: Double, inLow: Double, inClose: Double = 0, index: Int) -> Double {
        let deltas = deltas.peek(high: inHigh, low: inLow)!
        let selected = Leg.positive ? deltas.plus : deltas.minus
        let other = Leg.positive ? deltas.minus : deltas.plus
        guard selected > 0, selected > other else { return 0 }
        guard Leg.usesTrueRange else { return selected }
        let range = ranges.peek(high: inHigh, low: inLow)!
        return range <= 0 ? 0 : selected / range
    }

    mutating func update(inHigh: Double, inLow: Double, inClose: Double = 0, index: Int) -> Double? {
        let value = index > 0 ? peek(inHigh: inHigh, inLow: inLow, inClose: inClose, index: index) : nil
        _ = deltas.update(high: inHigh, low: inLow)
        if Leg.usesTrueRange { _ = ranges.update(high: inHigh, low: inLow, close: inClose) }
        return value
    }
}

// The general DI/DM arms clamp the new movement total to the decayed
// total. DI adds true range, and scales its ratio only in this arm.
struct SmoothedDirectionalMode<Leg: DirectionalLeg>: Sendable {
    private let period: Int
    private let inversePeriod: Double
    private var deltas = DirectionalDeltas()
    private var ranges = TrueRangeState()
    private var movement = 0.0
    private var totalRange = 0.0

    init(context: CalculationContext, optInTimePeriod: Int) {
        period = optInTimePeriod
        inversePeriod = 1 / Double(period)
    }

    func peek(inHigh: Double, inLow: Double, inClose: Double = 0, index: Int) -> Double {
        var copy = self
        return copy.update(inHigh: inHigh, inLow: inLow, inClose: inClose, index: index)!
    }

    mutating func update(inHigh: Double, inLow: Double, inClose: Double = 0, index: Int) -> Double? {
        let range = Leg.usesTrueRange ? ranges.update(high: inHigh, low: inLow, close: inClose) : nil
        guard let deltas = deltas.update(high: inHigh, low: inLow) else { return nil }
        let selected = Leg.positive ? deltas.plus : deltas.minus
        let other = Leg.positive ? deltas.minus : deltas.plus
        let delta = selected - other > 0 ? selected : 0
        let seeding = index < period
        let decayed = seeding ? movement : movement - movement * inversePeriod
        let next = decayed + delta
        // The C DI seed uses TA_MAX_GT (fmax on arm64), while DM and the
        // steady-state loops use the ordered conditional.
        if seeding && Leg.usesTrueRange {
            movement = Darwin.fmax(decayed, next)
        } else {
            movement = decayed > next ? decayed : next
        }
        guard let range else { return movement }
        if !seeding { totalRange -= totalRange * inversePeriod }
        totalRange += range
        return totalRange > 0 ? 100 * (movement / totalRange) : 0
    }
}
