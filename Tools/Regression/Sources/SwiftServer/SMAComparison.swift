import TALib

func verifySMA(_ params: Parameters) throws -> [String: Any] {
    let count = try require(params.gen_n)
    let period = try smaPeriod(params)
    // Exercise both the minimum legal warm-up and an opening that has
    // already produced several observations.
    let warmups = [period, min(count - 8, period + 17)]
    var results = StreamChecks()
    for warmup in warmups {
        let arguments = try params.corpusArguments() + [String(period), String(warmup)]
        let lines = try runReference(["SMA"] + arguments)
        guard lines.count == count + 1 else { throw ServerError.malformed }
        let header = lines[0].split(separator: " ")
        guard header.count == 3, let offset = Int(header[0]), let produced = Int(header[1]),
              let initial = Double(header[2]) else { throw ServerError.malformed }
        let bars = try lines.dropFirst().map { line in
            try line.split(separator: " ").map { try require(Double($0)) }
        }
        let input = try bars.map { try require($0.first) }
        let expected = try bars.dropFirst(offset).map { try require($0.dropFirst().first) }
        var stream = try context.openSMA(history: Array(input.prefix(warmup)), period: period)
        var unpeeked = stream
        let filled = try context.openSMAAndFill(history: input, period: period)
        let batch = try context.sma(input, period: period)

        results.fill = results.fill
            && filled.result.outputOffset == offset && filled.result.values.count == produced
            && filled.result.values.map(\.bitPattern) == expected.map(\.bitPattern)
            && filled.result == batch
        results.range = results.range
            && filled.stream.outputRange == offset...(count - 1)
            && stream.outputRange == offset...(warmup - 1)
        results.values = results.values && stream.value.bitPattern == initial.bitPattern
        for index in warmup..<count {
            let bar = bars[index]
            guard bar.count == 5 else { throw ServerError.malformed }
            let (observation, fill, peek, forming, update) = (bar[0], bar[1], bar[2], bar[3], bar[4])
            let firstPeek = try stream.peek(observation)
            let alternatePeek = try stream.peek(input[index - 1])
            let lastPeek = try stream.peek(observation)
            let before = stream.value
            let result = try stream.update(observation)
            let unpeekedResult = try unpeeked.update(observation)

            results.peek = results.peek
                && firstPeek.bitPattern == peek.bitPattern && alternatePeek.bitPattern == forming.bitPattern
                && lastPeek.bitPattern == firstPeek.bitPattern
                && before.bitPattern == expected[index - 1 - offset].bitPattern
                && unpeekedResult.bitPattern == result.bitPattern
            results.values = results.values
                && result.bitPattern == update.bitPattern && result.bitPattern == fill.bitPattern
                && stream.value.bitPattern == result.bitPattern
            results.range = results.range && stream.outputRange == offset...index
            results.bars += 1
        }
        results.legs += 1
        results.fillBars += filled.result.values.count
    }
    return results.response
}

struct StreamChecks {
    var fill = true
    var peek = true
    var range = true
    var values = true
    var legs = 0
    var bars = 0
    var fillBars = 0

    var response: [String: Any] {
        [
            "ok": fill && peek && range && values ? 1 : 0,
            "legs": legs, "fill_checked": 1, "fill_ok": fill ? 1 : 0, "fill_bars": fillBars,
            "peek_checked": bars, "peek_ok": peek ? 1 : 0,
            "peek_reps": bars, "peek_rep_ok": peek ? 1 : 0,
            "range_checked": 1, "range_ok": range ? 1 : 0, "range_legs": legs,
            "range_sites": 3, "range_sites_all": 3,
            "value_checked": 1, "value_ok": values ? 1 : 0, "value_legs": legs,
        ]
    }
}
