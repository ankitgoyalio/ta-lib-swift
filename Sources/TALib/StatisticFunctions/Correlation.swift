// Pinned CORREL rebases each series independently, then recomputes all
// bivariate sums against the new origins.
struct Correlation: RollingStatisticState {
    let lookback: Int
    private let inversePeriod: Double
    private let reseedInterval: Int
    private var remaining: Int
    private var shift = StatisticalPair()
    private var hasOrigin = false
    private var peak = StatisticalPair()
    private var sums = BivariateMoments()

    init(period: Int) {
        lookback = period - 1
        inversePeriod = 1.0 / Double(period)
        reseedInterval = 32 * period
        remaining = reseedInterval
    }

    mutating func prime(sample: (Int) -> StatisticalPair) {
        shift = sample(0)
        hasOrigin = true
        rebuild(count: lookback, sample: sample)
        peak = .init(x: sums.xx, y: sums.yy)
    }

    mutating func advance(sample: (Int) -> StatisticalPair) -> Double {
        // Period one has no retained prefix. Its first bar is its origin.
        if !hasOrigin { prime(sample: sample) }
        sums.add(deviation(of: sample(lookback)))
        if sums.xx > peak.x { peak.x = sums.xx }
        if sums.yy > peak.y { peak.y = sums.yy }

        var (squares, cross) = centeredMoments
        remaining -= 1
        if squares.x < 0.000001 * peak.x || squares.y < 0.000001 * peak.y || remaining <= 0 {
            remaining = reseedInterval
            var total = StatisticalPair()
            for index in 0...lookback {
                let value = sample(index)
                total.x += value.x
                total.y += value.y
            }
            shift = .init(x: total.x * inversePeriod, y: total.y * inversePeriod)
            rebuild(count: lookback + 1, sample: sample)
            (squares, cross) = centeredMoments

            let flatX = squares.x < 0.000001 * sums.xx
            let flatY = squares.y < 0.000001 * sums.yy
            if flatX || flatY {
                let latest = sample(lookback)
                if flatX { shift.x = latest.x }
                if flatY { shift.y = latest.y }
                rebuild(count: lookback + 1, sample: sample)
                (squares, cross) = centeredMoments
            }
            peak = .init(x: sums.xx, y: sums.yy)
            if squares.x < 0 { squares.x = 0 }
            if squares.y < 0 { squares.y = 0 }
        }

        var result = 0.0
        let product = squares.x * squares.y
        if squares.x > 1e-14 * sums.xx && squares.y > 1e-14 * sums.yy && product > 0 {
            result = cross / product.squareRoot()
            if result > 1 { result = 1 }
            if result < -1 { result = -1 }
        }
        sums.remove(deviation(of: sample(0)))
        return result
    }

    private var centeredMoments: (StatisticalPair, Double) {
        let x = sums.xx - sums.x * sums.x * inversePeriod
        let y = sums.yy - sums.y * sums.y * inversePeriod
        let cross = sums.xy - sums.x * sums.y * inversePeriod
        return (.init(x: x, y: y), cross)
    }

    private func deviation(of value: StatisticalPair) -> StatisticalPair {
        .init(x: value.x - shift.x, y: value.y - shift.y)
    }

    private mutating func rebuild(count: Int, sample: (Int) -> StatisticalPair) {
        sums = .init()
        for index in 0..<count { sums.add(deviation(of: sample(index))) }
    }
}
