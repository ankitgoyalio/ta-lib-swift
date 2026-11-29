protocol VolumeIndexDirection: Sendable {
    static func matches(_ volume: Double, previous: Double) -> Bool
}

// NVI and PVI use the same pinned cumulative transition with opposite
// volume comparisons. Both retain the last finite index on overflow.
struct VolumeIndex<Direction: VolumeIndexDirection>: Sendable {
    private var previousClose = 0.0
    private var previousVolume = 0.0
    private var value = 1000.0

    init(context: CalculationContext) {}

    static func batch(
        context: CalculationContext, inClose: [Double], inVolume: [Double], range: ClosedRange<Int>
    ) -> [Double] {
        var kernel = Self(context: context)
        return replayVolume(range: range, lookback: 0) { bar, index in
            kernel.update(inClose: inClose[bar], inVolume: inVolume[bar], index: index)
        }
    }

    func peek(inClose: Double, inVolume: Double, index: Int) -> Double {
        guard previousClose != 0, Direction.matches(inVolume, previous: previousVolume) else { return value }
        let candidate = value + ((inClose - previousClose) / previousClose) * value
        return candidate.isFinite ? candidate : value
    }

    mutating func update(inClose: Double, inVolume: Double, index: Int) -> Double? {
        value = peek(inClose: inClose, inVolume: inVolume, index: index)
        previousClose = inClose
        previousVolume = inVolume
        return value
    }
}
