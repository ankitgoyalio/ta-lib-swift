import Darwin

// LINEARREG and its four variants share the pinned sliding-sum trajectory.
// The initial scan and subsequent rescans walk from the oldest value forward.
struct LinearRegressionKernel<Output: LinearRegressionOutput>: Sendable {
    private var window: RollingWindow<Double>
    private var moments: Moments

    init(context: CalculationContext, optInTimePeriod: Int) {
        window = RollingWindow(capacity: optInTimePeriod)
        moments = Moments(period: optInTimePeriod)
    }

    static func batch(
        context: CalculationContext, inReal: [Double], optInTimePeriod: Int,
        range: ClosedRange<Int>
    ) -> [Double] {
        var moments = Moments(period: optInTimePeriod)
        let first = range.lowerBound
        moments.rebuild { inReal[first - optInTimePeriod + 1 + $0] }

        var output = [moments.value]
        output.reserveCapacity(range.count)
        for index in (first + 1)..<(range.upperBound + 1) {
            let start = index - optInTimePeriod + 1
            moments.advance(departing: inReal[start - 1], incoming: inReal[index]) {
                inReal[start + $0]
            }
            output.append(moments.value)
        }
        return output
    }

    func peek(inReal: Double, index: Int) -> Double {
        var candidate = moments
        candidate.advance(departing: window[0], incoming: inReal) {
            $0 == window.count - 1 ? inReal : window[$0 + 1]
        }
        return candidate.value
    }

    mutating func update(inReal: Double, index: Int) -> Double? {
        if window.count < window.capacity {
            window.append(inReal)
            guard window.count == window.capacity else { return nil }
            moments.rebuild { window[$0] }
        } else {
            moments.advance(departing: window[0], incoming: inReal) {
                $0 == window.count - 1 ? inReal : window[$0 + 1]
            }
            window.append(inReal)
        }
        return moments.value
    }

    private struct Moments: Sendable {
        let period: Int
        let sumX: Double
        let divisor: Double
        var remaining: Int
        var sumXY = 0.0
        var sumY = 0.0
        var sumAbs = 0.0

        init(period: Int) {
            self.period = period
            let count = Double(period)
            let lag = Double(period - 1)
            sumX = count * lag * 0.5
            let sumXSquared = count * lag * Double(2 * period - 1) / 6.0
            divisor = sumX * sumX - count * sumXSquared
            remaining = 32 * period
        }

        var value: Double {
            let slope = (Double(period) * sumXY - sumX * sumY) / divisor
            let intercept = (sumY - slope * sumX) / Double(period)
            return Output.project(slope: slope, intercept: intercept, period: period)
        }

        mutating func rebuild(_ sample: (Int) -> Double) {
            sumXY = 0
            sumY = 0
            sumAbs = 0
            for index in 0..<period {
                let value = sample(index)
                sumY += value
                sumXY += Double(period - 1 - index) * value
                sumAbs += abs(value)
            }
        }

        mutating func advance(departing: Double, incoming: Double, sample: (Int) -> Double) {
            let weightedTrailing = Double(period) * departing
            sumXY = sumXY + sumY - weightedTrailing
            sumY = sumY - departing + incoming
            sumAbs = sumAbs - abs(departing) + abs(incoming)
            remaining -= 1
            if remaining <= 0 || abs(weightedTrailing) > 100.0 * sumAbs {
                remaining = 32 * period
                rebuild(sample)
            }
        }
    }
}

protocol LinearRegressionOutput: Sendable {
    static func project(slope: Double, intercept: Double, period: Int) -> Double
}

enum RegressionEndpoint: LinearRegressionOutput {
    static func project(slope: Double, intercept: Double, period: Int) -> Double {
        intercept.addingProduct(slope, Double(period - 1))
    }
}

enum RegressionAngle: LinearRegressionOutput {
    static func project(slope: Double, intercept: Double, period: Int) -> Double {
        atan(slope) * (180.0 / 3.141592653589793)
    }
}

enum RegressionIntercept: LinearRegressionOutput {
    static func project(slope: Double, intercept: Double, period: Int) -> Double { intercept }
}

enum RegressionSlope: LinearRegressionOutput {
    static func project(slope: Double, intercept: Double, period: Int) -> Double { slope }
}

enum RegressionForecast: LinearRegressionOutput {
    static func project(slope: Double, intercept: Double, period: Int) -> Double {
        intercept.addingProduct(slope, Double(period))
    }
}
