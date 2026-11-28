/// Immutable settings for a group of calculations.
public struct CalculationContext: Sendable {
    public static let `default` = CalculationContext()

    /// The stabilization applied by EMA and functions that depend on it.
    public let emaStabilization: Stabilization
    /// The stabilization applied to Heikin-Ashi candles.
    public let haStabilization: Stabilization
    public let candleSettings: CandleSettings

    public init() {
        self.init(emaStabilization: .none, candleSettings: CandleSettings())
    }

    public init(emaStabilization: Stabilization) {
        self.init(emaStabilization: emaStabilization, candleSettings: CandleSettings())
    }

    public init(haStabilization: Stabilization) {
        self.init(emaStabilization: .none, candleSettings: CandleSettings(), haStabilization: haStabilization)
    }

    public init(candleSettings: CandleSettings) {
        self.init(emaStabilization: .none, candleSettings: candleSettings)
    }

    public init(emaStabilization: Stabilization, candleSettings: CandleSettings) {
        self.init(emaStabilization: emaStabilization, candleSettings: candleSettings, haStabilization: .none)
    }

    public init(emaStabilization: Stabilization, candleSettings: CandleSettings, haStabilization: Stabilization) {
        self.emaStabilization = emaStabilization
        self.candleSettings = candleSettings
        self.haStabilization = haStabilization
    }
}
