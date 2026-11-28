import TALib

private struct MACDPeriods {
    let fast: Int
    let slow: Int
    let signal: Int

    init(_ params: Parameters) throws {
        let metadata = try require(context.metadata(for: "MACD"))
        func resolve(_ value: Int?, name: String) throws -> Int {
            if let value, value != Int(Int32.min) { return value }
            guard case let .integer(defaultValue) = metadata.parameters.first(where: { $0.name == name })?.defaultValue
            else { throw ServerError.malformed }
            return defaultValue
        }
        fast = try resolve(params.optInFastPeriod, name: "optInFastPeriod")
        slow = try resolve(params.optInSlowPeriod, name: "optInSlowPeriod")
        signal = try resolve(params.optInSignalPeriod, name: "optInSignalPeriod")
    }

    var named: [String: ParameterValue] {
        ["optInFastPeriod": .integer(fast), "optInSlowPeriod": .integer(slow), "optInSignalPeriod": .integer(signal)]
    }
}

// The wire numbers the real outputs by position; the Swift catalog names them.
private let macdOutputs = [
    ("outMACD", "outReal"), ("outMACDSignal", "outReal1"), ("outMACDHist", "outReal2"),
]

func lookbackMACD(_ params: Parameters) throws -> [String: Any] {
    let periods = try MACDPeriods(params)
    do {
        let context = try emaContext(stabilization: params.unstablePeriod ?? 0)
        let lookback = try context.macdLookback(fastPeriod: periods.fast, slowPeriod: periods.slow, signalPeriod: periods.signal)
        return ["retCode": 0, "lookback": lookback]
    } catch let error as CalculationError {
        return ["retCode": retCode(error), "lookback": -1]
    }
}

func batchMACD(_ params: Parameters) throws -> [String: Any] {
    let start = try require(params.startIdx)
    let end = try require(params.endIdx)
    let input = try require(params.inReal).values
    let periods = try MACDPeriods(params)
    do {
        // The C wire can represent a reversed interval; ClosedRange cannot.
        if end < start {
            if start < 0 { throw CalculationError.invalidStartIndex(start) }
            throw CalculationError.invalidEndIndex(end)
        }
        let context = try emaContext(stabilization: params.unstablePeriod ?? 0)
        let clock = ContinuousClock()
        let began = clock.now
        let result = try context.calculate("MACD", inputs: ["inReal": .real(input)], parameters: periods.named, range: start...end)
        let elapsed = (clock.now - began).components
        var response: [String: Any] = [
            "retCode": 0, "outBegIdx": result.outputOffset ?? 0,
            "timing_ns": elapsed.seconds * 1_000_000_000 + elapsed.attoseconds / 1_000_000_000,
        ]
        for (name, field) in macdOutputs {
            guard case let .real(values) = result.values[name] else { throw ServerError.malformed }
            response["outNBElement"] = values.count
            response[field] = HexSeries.encode(values)
        }
        return response
    } catch let error as CalculationError {
        return ["retCode": retCode(error), "outBegIdx": 0, "outNBElement": 0,
                "outReal": "", "outReal1": "", "outReal2": ""]
    }
}

func verifyMACD(_ params: Parameters) throws -> [String: Any] {
    let count = try require(params.gen_n)
    let periods = try MACDPeriods(params)
    let stabilization = params.unstablePeriod ?? 0
    let context = try emaContext(stabilization: stabilization)
    let arguments = try params.corpusArguments() + [periods.fast, periods.slow, periods.signal, stabilization].map(String.init)
    var checks = StreamChecks()
    var outputOffset = 0
    for extra in [0, 17] {
        let lines = try runReference(["MACD"] + arguments + [String(extra)])
        guard lines.count == count + 1 else { throw ServerError.malformed }
        let header = lines[0].split(separator: " ")
        guard header.count == 10 else { throw ServerError.malformed }
        let numbers = try header.prefix(7).map { try require(Int($0)) }
        let (lookback, offset, produced) = (numbers[0], numbers[1], numbers[2])
        let (start, rangeOffset, rangeProduced, warmup) = (numbers[3], numbers[4], numbers[5], numbers[6])
        let initial = try header.suffix(3).map { try require(Double($0)).bitPattern }
        let bars = try lines.dropFirst().enumerated().map { index, line in
            let words = line.split(separator: " ")
            guard words.count == (produced > 0 && index >= warmup ? 16 : 7) else {
                throw ServerError.malformed
            }
            return try words.map { try require(Double($0)) }
        }
        let input = bars.map { $0[0] }
        let expected = bars.dropFirst(offset).prefix(produced).map { $0[1...3].map(\.bitPattern) }
        let ranged = bars.dropFirst(rangeOffset).prefix(rangeProduced).map { $0[4...6].map(\.bitPattern) }

        guard try context.macdLookback(fastPeriod: periods.fast, slowPeriod: periods.slow, signalPeriod: periods.signal)
            == lookback else { throw ServerError.macdMismatch("lookback") }
        let batch = try context.macd(input, fastPeriod: periods.fast, slowPeriod: periods.slow, signalPeriod: periods.signal)
        let rangedBatch = try context.macd(
            input, fastPeriod: periods.fast, slowPeriod: periods.slow, signalPeriod: periods.signal, range: start...(count - 1)
        )
        guard matches(batch, offset: offset, expected: expected),
              matches(rangedBatch, offset: rangeOffset, expected: ranged) else {
            throw ServerError.macdMismatch("batch or explicit range")
        }

        try checkShortMACDHistory(Array(input.prefix(lookback)), context: context, periods: periods, lookback: lookback)
        guard produced > 0 else { continue }

        let filled = try context.openMACDAndFill(
            history: input, fastPeriod: periods.fast, slowPeriod: periods.slow, signalPeriod: periods.signal
        )
        var stream = try context.openMACD(
            history: Array(input.prefix(warmup)), fastPeriod: periods.fast, slowPeriod: periods.slow, signalPeriod: periods.signal
        )
        var unpeeked = stream
        checks.fill = checks.fill && matches(filled.result, offset: offset, expected: expected)
        checks.range = checks.range && stream.outputRange == offset...(warmup - 1)
            && filled.stream.outputRange == offset...(count - 1)
        checks.values = checks.values && bits(stream.value) == initial && bits(filled.stream.value) == expected.last
        outputOffset = offset
        checks.fillBars += produced

        for index in warmup..<count {
            let bar = bars[index]
            let firstPeek = try bits(stream.peek(input[index]))
            let forming = try bits(stream.peek(input[index - 1]))
            let repeatPeek = try bits(stream.peek(input[index]))
            let prior = bits(stream.value)
            let updated = try bits(stream.update(input[index]))
            let untouched = try bits(unpeeked.update(input[index]))

            checks.peek = checks.peek && firstPeek == bar[7...9].map(\.bitPattern)
                && forming == bar[10...12].map(\.bitPattern) && repeatPeek == firstPeek
            checks.values = checks.values && prior == expected[index - offset - 1]
                && updated == bar[13...15].map(\.bitPattern) && updated == expected[index - offset]
                && updated == untouched && updated == bits(stream.value)
            checks.range = checks.range && stream.outputRange == offset...index
            checks.bars += 1
        }
        checks.legs += 1
    }

    if checks.legs == 0 { return ["ok": 1, "peek_ok": 1, "legs": 0] }
    var response = checks.response
    response["beg"] = outputOffset
    response["nb"] = count - outputOffset
    return response
}

private func bits(_ value: MACDValues<Double>) -> [UInt64] {
    [value.line.bitPattern, value.signal.bitPattern, value.histogram.bitPattern]
}

private func matches(_ result: BatchResult<MACDValues<[Double]>>, offset: Int, expected: [[UInt64]]) -> Bool {
    result.outputOffset == (expected.isEmpty ? nil : offset)
        && result.values.line.map(\.bitPattern) == expected.map { $0[0] }
        && result.values.signal.map(\.bitPattern) == expected.map { $0[1] }
        && result.values.histogram.map(\.bitPattern) == expected.map { $0[2] }
}

private func checkShortMACDHistory(
    _ history: [Double], context: CalculationContext, periods: MACDPeriods, lookback: Int
) throws {
    let expected = CalculationError.insufficientHistory(required: lookback + 1, actual: history.count)
    do {
        _ = try context.openMACD(
            history: history, fastPeriod: periods.fast, slowPeriod: periods.slow, signalPeriod: periods.signal
        )
        throw ServerError.macdMismatch("Open accepted insufficient history")
    } catch let error as CalculationError where error == expected {}
    do {
        _ = try context.openMACDAndFill(
            history: history, fastPeriod: periods.fast, slowPeriod: periods.slow, signalPeriod: periods.signal
        )
        throw ServerError.macdMismatch("OpenAndFill accepted insufficient history")
    } catch let error as CalculationError where error == expected {}
}
