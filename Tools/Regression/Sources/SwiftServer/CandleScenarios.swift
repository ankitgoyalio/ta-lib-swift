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
    func calculationContext() throws -> CalculationContext {
        guard let candleSettings else { return .default }
        let settings = candleSettings.map(\.setting)
        // TA_CandleSettingType wire order used by the pinned C scenario runner.
        guard settings.count == 11 else { throw ServerError.malformed }
        return CalculationContext(candleSettings: CandleSettings(
            bodyLong: settings[0], bodyVeryLong: settings[1], bodyShort: settings[2],
            bodyDoji: settings[3], shadowLong: settings[4], shadowVeryLong: settings[5],
            shadowShort: settings[6], shadowVeryShort: settings[7], near: settings[8],
            far: settings[9], equal: settings[10]
        ))
    }
}

func candleScenarioMetadata(_ request: Request) throws -> [String: Any] {
    let identifier = try require(request.params.funcName)
    let metadata = try require(CalculationContext.default.metadata(for: identifier))
    let parameters: [[Any]] = try metadata.parameters.map { parameter in
        guard case let .real(value) = parameter.defaultValue, case let .real(bounds) = parameter.bounds else {
            throw ServerError.catalogMismatch("\(identifier) candle scenario parameter type")
        }
        return [parameter.name, parameter.displayName, value, bounds.lowerBound, bounds.upperBound]
    }
    return [
        "identifier": metadata.identifier, "group": metadata.group, "name": metadata.name,
        "streaming": metadata.supportsStreaming,
        "inputs": metadata.inputs.map { [$0.name, $0.kind.rawValue] },
        "outputs": metadata.outputs.map { [$0.name, $0.kind.rawValue] },
        "parameters": parameters,
    ]
}

func verifyCandleScenario(_ request: Request) throws -> [String: Any] {
    let identifier = try require(request.params.funcName)
    let binding = try require(streamRegistration[identifier])
    let context = try request.params.calculationContext()
    let metadata = try require(context.metadata(for: identifier))
    let count = try require(request.params.gen_n)
    let lines = try require(request.params.candleScenario).map { $0[...] }
    let leg = try ReplayLeg(lines: lines, count: count, metadata: metadata)
    guard leg.offset == (try binding.lookback(context, request.fields)) else {
        throw ServerError.catalogMismatch("\(identifier) candle scenario Lookback")
    }
    var checks = try binding.replay(context, request.fields, leg, binding.comparison)
    checks.legs = 1
    return checks.response
}
