/// Extra observations processed by a recursive calculation before reporting its first value.
public struct Stabilization: Equatable, Sendable {
    public static let none = Stabilization(.bars(0))
    public static let automaticPrecision4 = Stabilization(.automaticPrecision4)
    public static let automaticPrecision8 = Stabilization(.automaticPrecision8)

    /// Use a fixed number of extra observations, from 0 through 100,000,000.
    public init(bars: Int) throws {
        self.init(.bars(try Validation.integer(
            bars, named: "stabilization", in: 0...Validation.maxIndex
        )))
    }

    enum Mode: Equatable, Sendable {
        case bars(Int)
        case automaticPrecision4
        case automaticPrecision8
    }

    let mode: Mode

    private init(_ mode: Mode) {
        self.mode = mode
    }
}

extension Stabilization {
    var heikinAshiBars: Int {
        // The pinned HA lookback rounds up 13 * K / 9 for each accuracy.
        switch mode {
        case let .bars(count): count
        case .automaticPrecision4: (13 * 10 + 8) / 9
        case .automaticPrecision8: (13 * 19 + 8) / 9
        }
    }
}
