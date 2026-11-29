/// The measurement used to set a candlestick threshold.
public enum CandleRange: Equatable, Sendable {
    case realBody
    case highLow
    case shadows
}

/// The immutable threshold settings for a candle measurement.
public struct CandleSetting: Equatable, Sendable {
    // TA_CANDLE_DEFAULT_SETTINGS in the pinned src/ta_common/ta_global.c.
    public static let defaultBodyLong = CandleSetting(
        validatedRange: .realBody, averagePeriod: 10, factor: 1
    )
    public static let defaultBodyVeryLong = CandleSetting(
        validatedRange: .realBody, averagePeriod: 10, factor: 3
    )
    public static let defaultBodyShort = CandleSetting(
        validatedRange: .realBody, averagePeriod: 10, factor: 1
    )
    public static let defaultBodyDoji = CandleSetting(
        validatedRange: .highLow, averagePeriod: 10, factor: 0.1
    )
    public static let defaultShadowLong = CandleSetting(
        validatedRange: .realBody, averagePeriod: 0, factor: 1
    )
    public static let defaultShadowVeryLong = CandleSetting(
        validatedRange: .realBody, averagePeriod: 0, factor: 2
    )
    public static let defaultShadowShort = CandleSetting(
        validatedRange: .shadows, averagePeriod: 10, factor: 1
    )
    public static let defaultShadowVeryShort = CandleSetting(
        validatedRange: .highLow, averagePeriod: 10, factor: 0.1
    )
    public static let defaultNear = CandleSetting(
        validatedRange: .highLow, averagePeriod: 5, factor: 0.2
    )
    public static let defaultFar = CandleSetting(
        validatedRange: .highLow, averagePeriod: 5, factor: 0.6
    )
    public static let defaultEqual = CandleSetting(
        validatedRange: .highLow, averagePeriod: 5, factor: 0.05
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
    public let bodyLong: CandleSetting
    public let bodyVeryLong: CandleSetting
    public let bodyShort: CandleSetting
    public let bodyDoji: CandleSetting
    public let shadowLong: CandleSetting
    public let shadowVeryLong: CandleSetting
    public let shadowShort: CandleSetting
    public let shadowVeryShort: CandleSetting
    public let near: CandleSetting
    public let far: CandleSetting
    public let equal: CandleSetting

    public init(bodyDoji: CandleSetting = .defaultBodyDoji) {
        self.init(bodyLong: .defaultBodyLong, bodyDoji: bodyDoji)
    }

    public init(
        bodyLong: CandleSetting = .defaultBodyLong,
        bodyVeryLong: CandleSetting = .defaultBodyVeryLong,
        bodyShort: CandleSetting = .defaultBodyShort,
        bodyDoji: CandleSetting = .defaultBodyDoji,
        shadowLong: CandleSetting = .defaultShadowLong,
        shadowVeryLong: CandleSetting = .defaultShadowVeryLong,
        shadowShort: CandleSetting = .defaultShadowShort,
        shadowVeryShort: CandleSetting = .defaultShadowVeryShort,
        near: CandleSetting = .defaultNear,
        far: CandleSetting = .defaultFar,
        equal: CandleSetting = .defaultEqual
    ) {
        self.bodyLong = bodyLong
        self.bodyVeryLong = bodyVeryLong
        self.bodyShort = bodyShort
        self.bodyDoji = bodyDoji
        self.shadowLong = shadowLong
        self.shadowVeryLong = shadowVeryLong
        self.shadowShort = shadowShort
        self.shadowVeryShort = shadowVeryShort
        self.near = near
        self.far = far
        self.equal = equal
    }
}
