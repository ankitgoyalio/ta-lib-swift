/// Immutable settings for a group of calculations.
public struct CalculationContext: Sendable {
    public static let `default` = CalculationContext()

    /// The stabilization applied by EMA and functions that depend on it.
    public let emaStabilization: Stabilization
    public let candleSettings: CandleSettings

    public init() {
        self.init(emaStabilization: .none, candleSettings: CandleSettings())
    }

    public init(emaStabilization: Stabilization) {
        self.init(emaStabilization: emaStabilization, candleSettings: CandleSettings())
    }

    public init(candleSettings: CandleSettings) {
        self.init(emaStabilization: .none, candleSettings: candleSettings)
    }

    public init(emaStabilization: Stabilization, candleSettings: CandleSettings) {
        self.emaStabilization = emaStabilization
        self.candleSettings = candleSettings
    }
}
