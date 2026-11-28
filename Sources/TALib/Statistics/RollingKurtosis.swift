// Shifted second and fourth central moments from pinned KURTOSIS.
// Keep the division for a flat window so its output is IEEE NaN.
struct Kurtosis: RollingStatisticState {
    let lookback: Int
    private let count: Double
    private let inversePeriod: Double
    private let coefficientA: Double
    private let coefficientB: Double
    private let reseedInterval: Int
    private var remaining: Int
    private var shift = 0.0
    private var total = 0.0
    private var squares = 0.0
    private var cubes = 0.0
    private var fourths = 0.0
    private var peakSquares = 0.0
    private var peakFourths = 0.0

    init(period: Int) {
        lookback = period - 1
        let count = Double(period)
        self.count = count
        inversePeriod = 1.0 / count
        coefficientA = count * (count + 1) / ((count - 1) * (count - 2) * (count - 3))
        coefficientB = 3 * (count - 1) * (count - 1) / ((count - 2) * (count - 3))
        reseedInterval = 32 * period
        remaining = reseedInterval
    }

    mutating func prime(sample: (Int) -> Double) {
        shift = sample(0)
        for index in 0..<lookback { accumulate(sample(index)) }
        peakSquares = squares
        peakFourths = fourths
    }

    mutating func advance(sample: (Int) -> Double) -> Double {
        accumulate(sample(lookback))
        if squares > peakSquares { peakSquares = squares }
        if fourths > peakFourths { peakFourths = fourths }
        var (residue, moment2, moment4) = centralMoments

        remaining -= 1
        if moment2 < 0.01 * peakSquares || moment4 < 0.01 * peakFourths || remaining <= 0 {
            remaining = reseedInterval
            var sum = 0.0
            for index in 0...lookback { sum += sample(index) }
            shift = sum * inversePeriod
            rebuild(sample: sample)
            (residue, moment2, moment4) = centralMoments
            if moment2 < 0.01 * squares || moment4 < 0.01 * fourths {
                shift += residue
                rebuild(sample: sample)
                (_, moment2, moment4) = centralMoments
            }
            peakSquares = squares
            peakFourths = fourths
        }

        let sampleVariance = moment2 / (count - 1)
        let result = coefficientA * (moment4 / (sampleVariance * sampleVariance)) - coefficientB
        let deviation = sample(0) - shift
        let squared = deviation * deviation
        total -= deviation
        squares -= squared
        cubes -= squared * deviation
        fourths -= squared * squared
        return result
    }

    private var centralMoments: (Double, Double, Double) {
        let residue = total * inversePeriod
        let squared = residue * residue
        let moment2 = squares - count * squared
        let moment4 = (fourths - 4 * residue * cubes).addingProduct(6 * squared, squares)
            - 3 * count * squared * squared
        return (residue, moment2, moment4)
    }

    private mutating func accumulate(_ value: Double) {
        let deviation = value - shift
        let squared = deviation * deviation
        total += deviation
        squares += squared
        cubes += squared * deviation
        fourths += squared * squared
    }

    private mutating func rebuild(sample: (Int) -> Double) {
        total = 0
        squares = 0
        cubes = 0
        fourths = 0
        for index in 0...lookback { accumulate(sample(index)) }
    }
}
