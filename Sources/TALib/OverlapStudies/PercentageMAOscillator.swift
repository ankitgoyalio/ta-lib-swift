// The pinned Batch body starts each MA at its own clamped range. The
// Composed stream opens both children at the beginning of the history.
struct PercentageMAOscillator: Sendable {
    private var fast: MAKernel
    private var slow: MAKernel
    private let slowLookback: Int
    private let windowed: Bool
    private var zeroRun = 0

    init(context: CalculationContext, optInFastPeriod: Int, optInSlowPeriod: Int, optInMAType: MovingAverageType) {
        let type = optInMAType
        let fastPeriod = min(optInFastPeriod, optInSlowPeriod)
        let slowPeriod = max(optInFastPeriod, optInSlowPeriod)
        fast = MAKernel(context: context, optInTimePeriod: fastPeriod, optInMAType: type)
        slow = MAKernel(context: context, optInTimePeriod: slowPeriod, optInMAType: type)
        slowLookback = context.resolvedMALookback(slowPeriod, type)
        windowed = Self.isWindowed(type)
    }

    static func batch(
        context: CalculationContext, inReal: [Double], optInFastPeriod: Int,
        optInSlowPeriod: Int, optInMAType: MovingAverageType, range: ClosedRange<Int>
    ) -> [Double] {
        let type = optInMAType
        let fastPeriod = min(optInFastPeriod, optInSlowPeriod)
        let slowPeriod = max(optInFastPeriod, optInSlowPeriod)
        let fastStart = max(range.lowerBound, context.resolvedMALookback(fastPeriod, type))
        let slowLookback = context.resolvedMALookback(slowPeriod, type)
        let slowStart = max(range.lowerBound, slowLookback)
        let fast = MAKernel.batch(context: context, inReal: inReal, optInTimePeriod: fastPeriod,
                                  optInMAType: type, range: fastStart...range.upperBound)
        let slow = MAKernel.batch(context: context, inReal: inReal, optInTimePeriod: slowPeriod,
                                  optInMAType: type, range: slowStart...range.upperBound)
        let windowed = isWindowed(type)
        var zeroRun = 0
        if windowed {
            for volume in inReal[(slowStart - slowLookback)..<slowStart] {
                zeroRun = volume == 0 ? zeroRun + 1 : 0
            }
        }
        return slow.indices.map { index in
            if windowed {
                zeroRun = inReal[slowStart + index] == 0 ? zeroRun + 1 : 0
                if zeroRun > slowLookback {
                    zeroRun = slowLookback
                    return 0
                }
            }
            return oscillator(fast[index + slowStart - fastStart], slow[index])
        }
    }

    func peek(inReal: Double, index: Int) -> Double {
        if windowed, inReal == 0, zeroRun == slowLookback { return 0 }
        return Self.oscillator(fast.peek(inReal: inReal, index: index),
                               slow.peek(inReal: inReal, index: index))
    }

    mutating func update(inReal: Double, index: Int) -> Double? {
        let fastValue = fast.update(inReal: inReal, index: index)
        let slowValue = slow.update(inReal: inReal, index: index)
        let deadWindow = windowed && inReal == 0 && zeroRun == slowLookback
        if windowed { zeroRun = inReal == 0 ? min(zeroRun + 1, slowLookback) : 0 }
        guard let fastValue, let slowValue else { return nil }
        return deadWindow ? 0 : Self.oscillator(fastValue, slowValue)
    }

    private static func isWindowed(_ type: MovingAverageType) -> Bool {
        type == .sma || type == .wma || type == .trima || type == .hma
    }

    private static func oscillator(_ fast: Double, _ slow: Double) -> Double {
        if -1e-14 < slow && slow < 1e-14 { return 0 }
        return ((fast - slow) / slow) * 100
    }
}
