// Pinned BETA fits returns, with each window starting one price before the
// first return. The two departing squared deviations are carried one bar.
struct Beta: RollingStatisticState {
    let lookback: Int
    private let count: Double
    private let reseedInterval: Int
    private var remaining: Int
    private var shift = StatisticalPair()
    private var leaving = StatisticalPair()
    private var sums = BivariateMoments()

    init(period: Int) {
        lookback = period
        count = Double(period)
        reseedInterval = 32 * period
        remaining = reseedInterval
    }

    mutating func prime(sample: (Int) -> StatisticalPair) {
        // With period one, the first return is formed by the first output bar.
        guard lookback > 1 else { return }
        anchor(to: sample(1), after: sample(0))
        for index in 1..<lookback {
            sums.add(deviation(of: sample(index), after: sample(index - 1)))
        }
    }

    mutating func advance(sample: (Int) -> StatisticalPair) -> Double {
        let latest = sample(lookback)
        let previous = sample(lookback - 1)
        if lookback == 1 && !hasFirstReturn {
            anchor(to: latest, after: previous)
        }
        sums.add(deviation(of: latest, after: previous))

        var scale = count * sums.xx
        var denominator = scale - sums.x * sums.x
        remaining -= 1
        if denominator < 0.000001 * scale
            || leaving.x > 1000 * sums.xx || leaving.y > 1000 * sums.yy || remaining <= 0 {
            remaining = reseedInterval
            var previous = sample(0)
            var total = StatisticalPair()
            for index in 1...lookback {
                let current = sample(index)
                if previous.x != 0 { total.x += (current.x - previous.x) / previous.x }
                if previous.y != 0 { total.y += (current.y - previous.y) / previous.y }
                previous = current
            }

            shift = .init(x: total.x / count, y: total.y / count)
            sums = .init()
            previous = sample(0)
            for index in 1...lookback {
                let current = sample(index)
                sums.add(deviation(of: current, after: previous))
                previous = current
            }
            scale = count * sums.xx
            denominator = scale - sums.x * sums.x
            if denominator < 0 { denominator = 0 }
        }

        let result = denominator > 1e-14 * scale ? (count * sums.xy - sums.x * sums.y) / denominator : 0
        let departed = deviation(of: sample(1), after: sample(0))
        leaving = .init(x: departed.x * departed.x, y: departed.y * departed.y)
        sums.remove(departed)
        return result
    }

    private var hasFirstReturn = false

    private mutating func anchor(to current: StatisticalPair, after previous: StatisticalPair) {
        if previous.x != 0 { shift.x = (current.x - previous.x) / previous.x }
        if previous.y != 0 { shift.y = (current.y - previous.y) / previous.y }
        hasFirstReturn = true
    }

    private func deviation(of current: StatisticalPair, after previous: StatisticalPair) -> StatisticalPair {
        .init(
            x: previous.x != 0 ? (current.x - previous.x) / previous.x - shift.x : -shift.x,
            y: previous.y != 0 ? (current.y - previous.y) / previous.y - shift.y : -shift.y
        )
    }
}
