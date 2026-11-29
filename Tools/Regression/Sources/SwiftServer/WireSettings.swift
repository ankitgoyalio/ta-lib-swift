import TALib

/// Adapts the pinned driver's stateful protocol to immutable Swift contexts.
struct WireSettings {
    private static let unstableSlots = 0..<37
    private static let unstableIDs = unstableSlots.compactMap(UnstableFunction.init(rawValue:))
    private static let defaults: [CandleSetting] = [
        .defaultBodyLong, .defaultBodyVeryLong, .defaultBodyShort, .defaultBodyDoji,
        .defaultShadowLong, .defaultShadowVeryLong, .defaultShadowShort, .defaultShadowVeryShort,
        .defaultNear, .defaultFar, .defaultEqual,
    ]

    private var stabilization: [UnstableFunction: Stabilization] = [:]
    private var candles: [CandleSetting]? = nil

    var usesSynchronizedSettings: Bool { candles != nil }

    static func allUnstableSettings(_ value: Stabilization) -> [UnstableFunction: Stabilization] {
        value == .none ? [:] : Dictionary(uniqueKeysWithValues: unstableIDs.map { ($0, value) })
    }

    mutating func apply(_ request: Request) throws {
        let params = request.params
        switch request.method {
        case "set_unstable_period":
            let id = try require(params.id)
            let value = try wireStabilization(require(params.period))
            if id == 65_535 {
                stabilization = Self.allUnstableSettings(value)
            } else {
                guard Self.unstableSlots.contains(id) else { throw ServerError.malformed }
                // Upstream also synchronizes reserved legacy slots. Swift has
                // no calculation associated with those slots.
                if let function = UnstableFunction(rawValue: id) { stabilization[function] = value }
            }
        case "restore_candle_default_settings":
            let index = try require(params.settingType)
            if index == Self.defaults.count {
                candles = Self.defaults
            } else {
                guard Self.defaults.indices.contains(index) else { throw ServerError.malformed }
                var settings = candles ?? Self.defaults
                settings[index] = Self.defaults[index]
                candles = settings
            }
        case "set_candle_settings":
            let index = try require(params.settingType)
            let range = try require(params.rangeType)
            let ranges: [CandleRange] = [.realBody, .highLow, .shadows]
            guard Self.defaults.indices.contains(index), ranges.indices.contains(range) else {
                throw ServerError.malformed
            }
            let factor = Double(bitPattern: try require(UInt64(require(params.factorBits), radix: 16)))
            var settings = candles ?? Self.defaults
            settings[index] = try CandleSetting(
                range: ranges[range], averagePeriod: require(params.avgPeriod), factor: factor
            )
            candles = settings
        default:
            throw ServerError.unsupported
        }
    }

    func context(for params: Parameters, binding: StreamBinding) throws -> CalculationContext {
        if let candles {
            // The handwritten tests synchronized every C setting before the call.
            return CalculationContext(stabilization: stabilization, candleSettings: candleSettingsFromWire(candles))
        }
        if !stabilization.isEmpty && params.unstablePeriod == nil {
            return CalculationContext(stabilization: stabilization)
        }
        return try binding.context(for: params)
    }
}
