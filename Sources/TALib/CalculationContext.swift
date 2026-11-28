/// Immutable settings for a group of calculations.
public struct CalculationContext: Sendable {
    public static let `default` = CalculationContext()

    /// The stabilization applied by EMA and functions that depend on it.
    public let emaStabilization: Stabilization

    public init() {
        self.init(emaStabilization: .none)
    }

    public init(emaStabilization: Stabilization) {
        self.emaStabilization = emaStabilization
    }
}
