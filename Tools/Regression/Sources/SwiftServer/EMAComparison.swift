import TALib

func emaContext(stabilization: Int) throws -> CalculationContext {
    CalculationContext(emaStabilization: try wireStabilization(stabilization))
}

func wireStabilization(_ value: Int) throws -> Stabilization {
    switch value {
    case 100_000_004: .automaticPrecision4
    case 100_000_008: .automaticPrecision8
    default: try Stabilization(bars: value)
    }
}

func verifyEMA(_ params: Parameters) throws -> [String: Any] {
    let count = try require(params.gen_n)
    let period = try timePeriod(params, for: "EMA")
    let stabilization = params.unstablePeriod ?? 0
    let context = try emaContext(stabilization: stabilization)
    let arguments = try params.corpusArguments() + [String(period), String(stabilization)]
    var checks = StreamChecks()
    var outputOffset = 0
    for extra in [0, 17] {
        let lines = try runReference(["EMA"] + arguments + [String(extra)])
        guard lines.count == count + 1 else { throw ServerError.malformed }
        let header = lines[0].split(separator: " ")
        guard header.count == 8 else { throw ServerError.malformed }
        let numbers = try header.prefix(7).map { try require(Int($0)) }
        let (lookback, offset, produced) = (numbers[0], numbers[1], numbers[2])
        let (start, rangeOffset, rangeProduced, warmup) = (numbers[3], numbers[4], numbers[5], numbers[6])
        let initial = try require(Double(header[7]))
        let bars = try lines.dropFirst().enumerated().map { index, line in
            let words = line.split(separator: " ")
            guard words.count == (produced > 0 && index >= warmup ? 6 : 3) else {
                throw ServerError.malformed
            }
            return try words.map { try require(Double($0)) }
        }
        let input = bars.map { $0[0] }
        let expected = bars.dropFirst(offset).prefix(produced).map { $0[1].bitPattern }
        let ranged = bars.dropFirst(rangeOffset).prefix(rangeProduced).map { $0[2].bitPattern }

        guard try context.emaLookback(period: period) == lookback else {
            throw ServerError.emaMismatch("lookback at period \(period), stabilization \(stabilization)")
        }
        let batch = try context.ema(input, period: period)
        let rangedBatch = try context.ema(input, period: period, range: start...(count - 1))
        guard batch.outputOffset == (produced > 0 ? offset : nil),
              batch.values.map(\.bitPattern) == expected,
              rangedBatch.outputOffset == (rangeProduced > 0 ? rangeOffset : nil),
              rangedBatch.values.map(\.bitPattern) == ranged else {
            throw ServerError.emaMismatch("batch at period \(period), stabilization \(stabilization)")
        }

        if lookback > 0 {
            try checkShortEMAHistory(Array(input.prefix(lookback)), context: context, period: period, lookback: lookback)
        }
        guard produced > 0 else { continue }

        let filled = try context.openEMAAndFill(history: input, period: period)
        var stream = try context.openEMA(history: Array(input.prefix(warmup)), period: period)
        var unpeeked = stream
        checks.fill = checks.fill && filled.result.outputOffset == offset
            && filled.result.values.map(\.bitPattern) == expected
        checks.range = checks.range && stream.outputRange == offset...(warmup - 1)
            && filled.stream.outputRange == offset...(count - 1)
        checks.values = checks.values && stream.value.bitPattern == initial.bitPattern
            && filled.stream.value.bitPattern == expected.last
        outputOffset = offset
        checks.fillBars += produced

        for index in warmup..<count {
            let bar = bars[index]
            let firstPeek = try stream.peek(bar[0])
            let forming = try stream.peek(input[index - 1])
            let repeatPeek = try stream.peek(bar[0])
            let prior = stream.value
            let updated = try stream.update(bar[0])
            let untouched = try unpeeked.update(bar[0])

            checks.peek = checks.peek && firstPeek.bitPattern == bar[3].bitPattern
                && forming.bitPattern == bar[4].bitPattern && repeatPeek.bitPattern == firstPeek.bitPattern
            checks.values = checks.values && prior.bitPattern == expected[index - offset - 1]
                && updated.bitPattern == bar[5].bitPattern && updated.bitPattern == expected[index - offset]
                && updated.bitPattern == untouched.bitPattern && updated.bitPattern == stream.value.bitPattern
            checks.range = checks.range && stream.outputRange == offset...index
            checks.bars += 1
        }
        checks.legs += 1
    }

    // Some Auto settings require more history than the default upstream corpus.
    if checks.legs == 0 { return ["ok": 1, "peek_ok": 1, "legs": 0] }
    var response = checks.response
    response["beg"] = outputOffset
    response["nb"] = count - outputOffset
    return response
}

private func checkShortEMAHistory(
    _ history: [Double], context: CalculationContext, period: Int, lookback: Int
) throws {
    let expected = CalculationError.insufficientHistory(required: lookback + 1, actual: history.count)
    do {
        _ = try context.openEMA(history: history, period: period)
        throw ServerError.emaMismatch("Open accepted insufficient history")
    } catch let error as CalculationError where error == expected {}
    do {
        _ = try context.openEMAAndFill(history: history, period: period)
        throw ServerError.emaMismatch("OpenAndFill accepted insufficient history")
    } catch let error as CalculationError where error == expected {}
}
