import TALib

struct CandleSettingField: Decodable {
    let setting: CandleSetting

    init(from decoder: any Decoder) throws {
        var row = try decoder.unkeyedContainer()
        let rangeCode = try row.decode(Int.self)
        let period = try row.decode(Int.self)
        let factor = try row.decode(Double.self)
        let ranges: [CandleRange] = [.realBody, .highLow, .shadows]
        guard ranges.indices.contains(rangeCode), row.isAtEnd else { throw ServerError.malformed }
        setting = try CandleSetting(range: ranges[rangeCode], averagePeriod: period, factor: factor)
    }
}

extension Parameters {
    func calculationContext(
        stabilizationFunction: UnstableFunction? = nil, additionalStabilizationFunctions: [UnstableFunction] = []
    ) throws -> CalculationContext {
        var stabilization: [UnstableFunction: Stabilization] = [:]
        if let unstablePeriod {
            let value = try wireStabilization(unstablePeriod)
            if let stabilizationFunction { stabilization[stabilizationFunction] = value }
            for function in additionalStabilizationFunctions { stabilization[function] = value }
        }
        guard let candleSettings else { return CalculationContext(stabilization: stabilization) }
        let settings = candleSettings.map(\.setting)
        guard settings.count == 11 else { throw ServerError.malformed }
        return CalculationContext(stabilization: stabilization, candleSettings: candleSettingsFromWire(settings))
    }
}

// TA_CandleSettingType wire order used by the pinned C tools.
func candleSettingsFromWire(_ settings: [CandleSetting]) -> CandleSettings {
    CandleSettings(
        bodyLong: settings[0], bodyVeryLong: settings[1], bodyShort: settings[2],
        bodyDoji: settings[3], shadowLong: settings[4], shadowVeryLong: settings[5],
        shadowShort: settings[6], shadowVeryShort: settings[7], near: settings[8],
        far: settings[9], equal: settings[10]
    )
}

func verifyCandleScenario(_ request: Request) throws -> [String: Any] {
    let identifier = try require(request.params.funcName)
    let binding = try require(streamRegistration[identifier])
    let context = try request.params.calculationContext()
    let metadata = try require(context.metadata(for: identifier))
    let count = try require(request.params.gen_n)
    let lines = try require(request.params.candleScenario).map { $0[...] }
    let parameters = try request.fields.parameters(metadata)
    let lookback = try context.lookback(identifier, parameters: parameters)
    let replay = try verifyBatchFixtures(
        lines, count: count, context: context, metadata: metadata,
        parameters: parameters, binding: binding, fields: request.fields, lookback: lookback
    )
    let leg = try ReplayLeg(lines: replay, count: count, metadata: metadata)
    guard leg.offset == lookback else {
        throw ServerError.catalogMismatch("\(identifier) candle scenario Lookback")
    }
    var checks = try binding.replay(context, request.fields, leg, binding.comparison)
    checks.legs = 1
    return checks.response
}
