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

/// IDs of the TA-Lib functions with configurable stabilization.
public enum UnstableFunction: Int, Sendable {
    case adx = 0
    case atr = 2
    case cmo = 3
    case dx = 4
    case ema = 5
    case htDcperiod = 6
    case htDcphase = 7
    case htPhasor = 8
    case htSine = 9
    case htTrendline = 10
    case htTrendmode = 11
    case kama = 13
    case mama = 14
    case minusDi = 16
    case minusDm = 17
    case natr = 18
    case plusDi = 19
    case plusDm = 20
    case rsi = 21
    case t3 = 23
    case rma = 24
    case ha = 25
    case rvi = 26
    case frama = 27
    case mcgd = 28
    case vidya = 29
    case stc = 30
    case swakGauss = 31
    case swakButter = 32
    case swakHp = 33
    case swak2php = 34
    case swakBp = 35
    case fisher = 36
}

extension Stabilization {
    func resolve(precision4: @autoclosure () -> Int, precision8: @autoclosure () -> Int) -> Int {
        switch mode {
        case let .bars(count): count
        case .automaticPrecision4: precision4()
        case .automaticPrecision8: precision8()
        }
    }
}
