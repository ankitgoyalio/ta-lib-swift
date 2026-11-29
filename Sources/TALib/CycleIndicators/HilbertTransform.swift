import Darwin

/// The pinned Hilbert functions start with the same four-bar WMA, then
/// discard different amounts of smoothed history before running the transform.
struct HilbertTransform: Sendable {
    static let degreesPerRadian = 45.0 / atan(1.0)
    static let radiansPerTurn = atan(1.0) * 8

    let firstTransformIndex: Int
    private var smoother = HilbertPriceSmoother()
    private var even = HilbertParity()
    private var odd = HilbertParity()
    private var detrenderLag = ThreeBarLag()
    private var cycle = HilbertCyclePeriod()
    private var smoothPeriod = 0.0

    init(firstTransformIndex: Int) {
        self.firstTransformIndex = firstTransformIndex
    }

    struct Sample {
        let smoothedPrice: Double
        let inPhase: Double
        let quadrature: Double
        let smoothPeriod: Double

        var roundedPeriod: Int {
            let rounded = smoothPeriod + 0.5
            // The reference uses zero when the recursive period is NaN.
            return rounded >= 0 ? Int(rounded) : 0
        }
    }

    mutating func update(price: Double, index: Int) -> Sample? {
        let smoothed = smoother.update(price: price, index: index)
        guard index >= firstTransformIndex else { return nil }

        let factor = cycle.adjustment
        let inPhase = detrenderLag.oldest
        let components = if index.isMultiple(of: 2) {
            even.update(smoothed, inPhase: inPhase, factor: factor)
        } else {
            odd.update(smoothed, inPhase: inPhase, factor: factor)
        }
        detrenderLag.push(components.detrender)

        let period = cycle.update(
            inPhase: inPhase, quadrature: components.quadrature,
            shiftedInPhase: components.jI, shiftedQuadrature: components.jQ,
            degreesPerRadian: Self.degreesPerRadian
        )
        smoothPeriod = (0.33 * period).addingProduct(0.67, smoothPeriod)
        return Sample(smoothedPrice: smoothed, inPhase: inPhase, quadrature: components.quadrature, smoothPeriod: smoothPeriod)
    }
}

/// Shared period recurrence from the pinned MAMA and Hilbert bodies.
struct HilbertCyclePeriod: Sendable {
    private var previousI2 = 0.0
    private var previousQ2 = 0.0
    private var real = 0.0
    private var imaginary = 0.0
    private var period = 0.0

    var adjustment: Double { 0.54.addingProduct(0.075, period) }

    @discardableResult
    mutating func update(
        inPhase: Double, quadrature: Double, shiftedInPhase: Double, shiftedQuadrature: Double,
        degreesPerRadian: Double
    ) -> Double {
        let q2 = (0.8 * previousQ2).addingProduct(0.2, quadrature + shiftedInPhase)
        let i2 = (0.8 * previousI2).addingProduct(0.2, inPhase - shiftedQuadrature)
        let dot = (q2 * previousQ2).addingProduct(i2, previousI2)
        real = (0.2 * dot).addingProduct(0.8, real)
        imaginary = (0.2 * (i2 * previousQ2 - q2 * previousI2)).addingProduct(0.8, imaginary)
        previousQ2 = q2
        previousI2 = i2

        let previousPeriod = period
        if imaginary != 0 && real != 0 {
            period = 360 / (atan(imaginary / real) * degreesPerRadian)
        }
        if period > 1.5 * previousPeriod { period = 1.5 * previousPeriod }
        if period < 0.67 * previousPeriod { period = 0.67 * previousPeriod }
        if period < 6 { period = 6 }
        if period > 50 { period = 50 }
        period = (0.8 * previousPeriod).addingProduct(0.2, period)
        return period
    }
}

private struct HilbertPriceSmoother: Sendable {
    private var sum = 0.0
    private var weightedSum = 0.0
    private var trailing = 0.0
    private var prices = ThreeBarLag()

    mutating func update(price: Double, index: Int) -> Double {
        let smoothed: Double
        switch index {
        case 0:
            sum = price
            weightedSum = price
            smoothed = 0
        case 1, 2:
            sum += price
            weightedSum += price * Double(index + 1)
            smoothed = 0
        default:
            sum += price
            sum -= trailing
            weightedSum += price * 4
            trailing = prices.oldest
            smoothed = weightedSum * 0.1
            weightedSum -= sum
        }
        prices.push(price)
        return smoothed
    }
}

private struct HilbertParity: Sendable {
    private var detrender = HilbertTap()
    private var quadrature = HilbertTap()
    private var jI = HilbertTap()
    private var jQ = HilbertTap()

    mutating func update(_ price: Double, inPhase: Double, factor: Double)
        -> (detrender: Double, quadrature: Double, jI: Double, jQ: Double)
    {
        let detrended = detrender.update(price, factor: factor)
        let q = quadrature.update(detrended, factor: factor)
        return (detrended, q, jI.update(inPhase, factor: factor), jQ.update(q, factor: factor))
    }
}

private struct HilbertTap: Sendable {
    private var input = 0.0
    private var previousWeightedInput = 0.0
    private var lag = ThreeBarLag()

    mutating func update(_ next: Double, factor: Double) -> Double {
        let newest = 0.0962 * next
        var transformed = -lag.oldest
        lag.push(newest)
        transformed += newest
        transformed -= previousWeightedInput
        previousWeightedInput = 0.5769 * input
        transformed += previousWeightedInput
        input = next
        return transformed * factor
    }
}

private struct ThreeBarLag: Sendable {
    private var newest = 0.0
    private var middle = 0.0
    private(set) var oldest = 0.0

    mutating func push(_ value: Double) {
        oldest = middle
        middle = newest
        newest = value
    }
}
