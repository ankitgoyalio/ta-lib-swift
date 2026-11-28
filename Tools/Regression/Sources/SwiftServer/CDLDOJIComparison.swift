import TALib

func batchCDLDOJI(_ params: Parameters) throws -> [String: Any] {
    let context = try params.calculationContext()
    let start = try require(params.startIdx)
    let end = try require(params.endIdx)
    let inputs: [String: NumericSeries] = try [
        "inOpen": .real(require(params.inOpen).values),
        "inHigh": .real(require(params.inHigh).values),
        "inLow": .real(require(params.inLow).values),
        "inClose": .real(require(params.inClose).values),
    ]
    do {
        guard start >= 0 else { throw CalculationError.invalidStartIndex(start) }
        guard end >= start else { throw CalculationError.invalidEndIndex(end) }
        let clock = ContinuousClock()
        let began = clock.now
        let result = try context.calculate("CDLDOJI", inputs: inputs, range: start...end)
        let elapsed = (clock.now - began).components
        let nanoseconds = elapsed.seconds * 1_000_000_000 + elapsed.attoseconds / 1_000_000_000
        guard case let .integer(values) = result.values["outInteger"] else { throw ServerError.malformed }
        return ["retCode": 0, "outBegIdx": result.outputOffset ?? 0,
                "outNBElement": values.count, "outInteger": values, "timing_ns": nanoseconds]
    } catch let error as CalculationError {
        return ["retCode": retCode(error), "outBegIdx": 0, "outNBElement": 0, "outInteger": [Int]()]
    }
}

func verifyCDLDOJI(_ params: Parameters) throws -> [String: Any] {
    let count = try require(params.gen_n)
    let corpus = try params.corpusArguments()
    var settings: [(cRange: Int, context: CalculationContext)] = [(1, .default)]
    if params.candleLegs == 1 {
        for (code, range, period, factor): (Int, CandleRange, Int, Double) in [
            (1, .highLow, 15, 0.25),
            (0, .realBody, 0, 1.0),
            (2, .shadows, 3, 0.4),
            (2, .shadows, 0, 0.5),
        ] {
            let bodyDoji = try CandleSetting(range: range, averagePeriod: period, factor: factor)
            settings.append((code, CalculationContext(candleSettings: CandleSettings(bodyDoji: bodyDoji))))
        }
    }

    var checks = StreamChecks()
    for (range, context) in settings {
        let setting = context.candleSettings.bodyDoji
        let minimum = setting.averagePeriod + 1
        for warmup in [minimum, min(count - 1, minimum + 17)] where warmup < count {
            let arguments = ["CDLDOJI"] + corpus
                + [String(warmup), String(range), String(setting.averagePeriod), String(setting.factor)]
            try compareCDLDOJI(context, count: count, warmup: warmup, arguments: arguments, checks: &checks)
        }
    }
    guard checks.legs > 0 else { throw ServerError.malformed }
    return checks.response
}

private struct Candle {
    let open: Double
    let high: Double
    let low: Double
    let close: Double
}

private func compareCDLDOJI(
    _ context: CalculationContext, count: Int, warmup: Int, arguments: [String], checks: inout StreamChecks
) throws {
    let lines = try runReference(arguments)
    guard lines.count == count + 1 else { throw ServerError.malformed }
    let header = try lines[0].split(separator: " ").map { try require(Int($0)) }
    guard header.count == 8 else { throw ServerError.malformed }
    let (lookback, initial, offset, produced) = (header[0], header[1], header[2], header[3])
    let (batchOffset, batchCount, tailOffset, tailCount) = (header[4], header[5], header[6], header[7])
    guard (0..<warmup).contains(offset), (0..<count).contains(batchOffset),
          tailOffset == warmup else { throw ServerError.malformed }
    let rows = try lines.dropFirst().enumerated().map { index, line in
        let fields = line.split(separator: " ")
        guard fields.count == (index < warmup ? 6 : 10) else { throw ServerError.malformed }
        let prices = try fields.prefix(4).map { try require(Double($0)) }
        let outputs = try fields.dropFirst(4).map { try require(Int($0)) }
        return (bar: Candle(open: prices[0], high: prices[1], low: prices[2], close: prices[3]), outputs: outputs)
    }
    let bars = rows.map(\.bar)
    let open = bars.map(\.open), high = bars.map(\.high), low = bars.map(\.low), close = bars.map(\.close)
    var stream = try context.openCDLDOJI(
        open: Array(open.prefix(warmup)), high: Array(high.prefix(warmup)),
        low: Array(low.prefix(warmup)), close: Array(close.prefix(warmup))
    )
    var unpeeked = stream
    let filled = try context.openCDLDOJIAndFill(open: open, high: high, low: low, close: close)
    let batch = try context.cdldoji(open: open, high: high, low: low, close: close)
    let tail = try context.cdldoji(open: open, high: high, low: low, close: close, range: warmup...(count - 1))

    checks.fill = checks.fill && filled.result.outputOffset == offset && filled.result.values.count == produced
        && filled.result.values == rows.dropFirst(offset).map { $0.outputs[0] }
        && filled.stream.value == rows[count - 1].outputs[0]
    checks.range = checks.range && context.cdldojiLookback() == lookback
        && stream.outputRange == offset...(warmup - 1) && filled.stream.outputRange == offset...(count - 1)
        && batch.outputOffset == batchOffset && batch.values.count == batchCount
        && tail.outputOffset == tailOffset && tail.values.count == tailCount
    checks.values = checks.values && stream.value == initial
        && batch.values == rows.dropFirst(batchOffset).map { $0.outputs[1] }
        && tail.values == rows.dropFirst(tailOffset).map { $0.outputs[5] }

    for index in warmup..<count {
        let (bar, expected) = rows[index]
        let previous = rows[index - 1].bar
        let peek = try stream.peek(open: bar.open, high: bar.high, low: bar.low, close: bar.close)
        let forming = try stream.peek(open: previous.open, high: previous.high, low: previous.low, close: previous.close)
        let repeated = try stream.peek(open: bar.open, high: bar.high, low: bar.low, close: bar.close)
        let before = stream.value
        let updated = try stream.update(open: bar.open, high: bar.high, low: bar.low, close: bar.close)
        let unpeekedValue = try unpeeked.update(open: bar.open, high: bar.high, low: bar.low, close: bar.close)

        checks.peek = checks.peek && peek == expected[2] && forming == expected[3] && repeated == peek
            && before == rows[index - 1].outputs[0] && updated == unpeekedValue
        checks.values = checks.values && updated == expected[4] && updated == expected[0] && stream.value == updated
        checks.range = checks.range && stream.outputRange == offset...index
        checks.bars += 1
    }
    checks.legs += 1
    checks.fillBars += filled.result.values.count
}
