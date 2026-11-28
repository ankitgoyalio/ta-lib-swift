/// The measurement used to set a candlestick threshold.
public enum CandleRange: Equatable, Sendable {
    case realBody
    case highLow
    case shadows
}

/// The immutable threshold settings for a candle measurement.
public struct CandleSetting: Equatable, Sendable {
    /// The pinned TA-Lib default for BodyDoji.
    public static let defaultBodyDoji = CandleSetting(
        validatedRange: .highLow, averagePeriod: 10, factor: 0.1
    )

    public let range: CandleRange
    public let averagePeriod: Int
    public let factor: Double

    /// An average period of zero measures the current candle.
    public init(range: CandleRange, averagePeriod: Int, factor: Double) throws {
        _ = try Validation.integer(averagePeriod, named: "averagePeriod", in: 0...Validation.maxIndex)
        guard factor.isFinite, factor >= 0 else { throw CalculationError.invalidParameter(name: "factor") }
        self.init(validatedRange: range, averagePeriod: averagePeriod, factor: factor)
    }

    private init(validatedRange range: CandleRange, averagePeriod: Int, factor: Double) {
        self.range = range
        self.averagePeriod = averagePeriod
        self.factor = factor
    }

    func measure(_ open: Double, _ high: Double, _ low: Double, _ close: Double) -> Double {
        switch range {
        case .realBody: return abs(close - open)
        case .highLow: return high - low
        case .shadows:
            let upper = high - (close >= open ? close : open)
            let lower = (close >= open ? open : close) - low
            return upper + lower
        }
    }

    func threshold(_ total: Double, _ open: Double, _ high: Double, _ low: Double, _ close: Double) -> Double {
        let average = averagePeriod == 0 ? measure(open, high, low, close) : total / Double(averagePeriod)
        return factor * average / (range == .shadows ? 2.0 : 1.0)
    }
}

/// Candle measurements used by a calculation context.
public struct CandleSettings: Equatable, Sendable {
    public let bodyDoji: CandleSetting

    public init(bodyDoji: CandleSetting = .defaultBodyDoji) {
        self.bodyDoji = bodyDoji
    }
}
