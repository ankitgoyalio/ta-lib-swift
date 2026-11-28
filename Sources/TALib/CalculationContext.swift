/// Immutable settings for a group of calculations.
public struct CalculationContext: Sendable {
    public static let `default` = CalculationContext()

    private let stabilizationSettings: [UnstableFunction: Stabilization]

    /// The stabilization applied by EMA and functions that depend on it.
    public var emaStabilization: Stabilization { stabilization(for: .ema) }
    public let candleSettings: CandleSettings

    public init() {
        self.init(stabilization: [:])
    }

    public init(emaStabilization: Stabilization) {
        self.init(stabilization: [.ema: emaStabilization])
    }

    public init(candleSettings: CandleSettings) {
        self.init(stabilization: [:], candleSettings: candleSettings)
    }

    public init(emaStabilization: Stabilization, candleSettings: CandleSettings) {
        self.init(stabilization: [.ema: emaStabilization], candleSettings: candleSettings)
    }

    public init(stabilization: [UnstableFunction: Stabilization], candleSettings: CandleSettings = CandleSettings()) {
        self.stabilizationSettings = stabilization
        self.candleSettings = candleSettings
    }

    public func stabilization(for function: UnstableFunction) -> Stabilization {
        stabilizationSettings[function] ?? .none
    }

    func resolvedAutomaticOffset(for function: UnstableFunction, offset: Int) -> Int {
        resolvedStabilization(for: function, precision4: offset, precision8: offset)
            - resolvedStabilization(for: function, precision4: 0, precision8: 0)
    }

    func resolvedStabilization(
        for function: UnstableFunction, precision4: @autoclosure () -> Int, precision8: @autoclosure () -> Int
    ) -> Int {
        stabilization(for: function).resolve(precision4: precision4(), precision8: precision8())
    }
}
