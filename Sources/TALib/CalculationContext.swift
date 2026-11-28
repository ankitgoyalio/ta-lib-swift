/// Immutable settings for a group of calculations.
public struct CalculationContext: Sendable {
    public static let `default` = CalculationContext()

    public let candleSettings: CandleSettings

    public init() {
        self.init(candleSettings: CandleSettings())
    }

    public init(candleSettings: CandleSettings) {
        self.candleSettings = candleSettings
    }
}
