import Darwin

struct DominantCyclePhase: Sendable {
    private var prices = HilbertPriceHistory()
    private(set) var value = 0.0

    static func sinePair(phase: Double) -> (sine: Double, leadSine: Double) {
        let radiansPerDegree = 1 / HilbertTransform.degreesPerRadian
        return (sin(phase * radiansPerDegree), sin((phase + 45) * radiansPerDegree))
    }

    mutating func update(_ sample: HilbertTransform.Sample) -> Double {
        prices.push(sample.smoothedPrice)
        let period = sample.roundedPeriod
        var real = 0.0
        var imaginary = 0.0
        for lag in 0..<period {
            let angle = Double(lag) * HilbertTransform.radiansPerTurn / Double(period)
            let price = prices[lag: lag]
            real += sin(angle) * price
            imaginary += cos(angle) * price
        }

        let magnitude = abs(imaginary)
        if magnitude > 0 {
            value = atan(real / imaginary) * HilbertTransform.degreesPerRadian
        } else if magnitude <= 0.01 {
            if real < 0 { value -= 90 }
            if real > 0 { value += 90 }
        }
        value += 90
        value += 360 / sample.smoothPeriod
        if imaginary < 0 { value += 180 }
        if value > 315 { value -= 360 }
        return value
    }
}
