import TALib

struct StreamFixtureSettings {
    var candles = CandleSettings()
    var referenceArguments: [String] = []
}

func streamFixtureSettings(_ identifier: String, customCandles: Bool) throws -> [StreamFixtureSettings] {
    var settings = [StreamFixtureSettings()]
    if identifier == "CDLDOJI", customCandles {
        for (code, range, period, factor): (Int, CandleRange, Int, Double) in [
            (1, .highLow, 15, 0.25),
            (0, .realBody, 0, 1.0),
            (2, .shadows, 3, 0.4),
            (2, .shadows, 0, 0.5),
        ] {
            let bodyDoji = try CandleSetting(range: range, averagePeriod: period, factor: factor)
            settings.append(StreamFixtureSettings(
                candles: CandleSettings(bodyDoji: bodyDoji),
                referenceArguments: [String(code), String(period), String(factor)]
            ))
        }
    }
    return settings
}

/// Compare the full and ranged C batches carried alongside the prototype stream legs.
func verifyBatchFixtures(
    _ lines: [Substring], count: Int, context: CalculationContext, metadata: FunctionMetadata,
    parameters: [String: ParameterValue], binding: StreamBinding, fields: WireFields, lookback: Int
) throws -> ArraySlice<Substring> {
    guard binding.checksBatchFixtures else { return lines[...] }
    let header = try require(lines.first).split(separator: " ")
    guard header.count == 2, header[0] == "batch", let cases = Int(header[1]), (1...2).contains(cases),
          lines.count >= cases + 3 else { throw ServerError.malformed }
    let columns = try fixtureColumns(lines[1].split(separator: " "), rows: count, series: metadata.inputs)
    let inputs = Dictionary(uniqueKeysWithValues: zip(metadata.inputs.map(\.name), columns))
    for line in lines[2..<(2 + cases)] {
        let fields = line.split(separator: " ")
        guard fields.count >= 3, let start = Int(fields[0]), let offset = Int(fields[1]),
              let produced = Int(fields[2]), (0..<count).contains(start), (0...count).contains(produced)
        else { throw ServerError.malformed }
        let expected = try fixtureColumns(Array(fields.dropFirst(3)), rows: produced, series: metadata.outputs)
        let result = try context.calculate(metadata.identifier, inputs: inputs, parameters: parameters, range: start...(count - 1))
        let actual = try metadata.outputs.map { try require(result.values[$0.name]) }
        guard result.outputOffset == (produced == 0 ? nil : offset),
              zip(actual, expected).allSatisfy({ binding.comparison.matches($0.scalars, $1.scalars) })
        else { throw ServerError.catalogMismatch("\(metadata.identifier) prototype Batch at start \(start)") }
    }
    if lookback >= count {
        for operation in [StreamOperation.open, .fill] {
            do {
                _ = try binding.open(context, fields, columns, operation)
                throw ServerError.catalogMismatch("\(metadata.identifier) opened with insufficient Warm-up History")
            } catch let error as CalculationError where error == .insufficientHistory(required: lookback + 1, actual: count) {}
        }
    }
    return lines.dropFirst(cases + 2)
}

private func fixtureColumns(_ tokens: [Substring], rows: Int, series: [SeriesMetadata]) throws -> [NumericSeries] {
    let width = series.count
    guard tokens.count == width * rows else { throw ServerError.malformed }
    return try series.enumerated().map { column, metadata in
        let values = try (0..<rows).map { try Scalar(tokens[$0 * width + column], kind: metadata.kind) }
        return try NumericSeries(values, kind: metadata.kind)
    }
}
