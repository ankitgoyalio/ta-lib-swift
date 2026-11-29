import Foundation
import TALib

struct StreamBinding: Sendable {
    var unstableFunction: UnstableFunction? = nil
    var additionalUnstableFunctions: [UnstableFunction] = []
    var inputAliases: [String: String] = [:]
    var checksBatchFixtures = false
    let comparison: ComparisonLane
    let open: @Sendable (CalculationContext, WireFields, [NumericSeries], StreamOperation) throws -> (Int?, [NumericSeries])
    let replay: @Sendable (CalculationContext, WireFields, ReplayLeg, ComparisonLane) throws -> StreamChecks

    func context(for params: Parameters) throws -> CalculationContext {
        try params.calculationContext(
            stabilizationFunction: unstableFunction, additionalStabilizationFunctions: additionalUnstableFunctions
        )
    }
}

func catalogBatch(
    _ identifier: String, _ request: Request, _ binding: StreamBinding, using context: CalculationContext, replayFixture: Bool
) throws -> [String: Any] {
    let metadata = try require(context.metadata(for: identifier))
    let params = request.params
    let inputs = try metadata.inputs.map { series in
        try request.fields.series(series, alias: binding.inputAliases[series.name])
    }
    let wantsHash = params.want_hash == 1
    do {
        if let mode = params.bench_mode {
            guard mode == 1 || mode == 2 else { throw ServerError.unsupported }
            let (offset, outputs) = try binding.open(context, request.fields, inputs, mode == 2 ? .fill : .open)
            return try wireResult(offset: offset, outputs: outputs, wantsHash: false)
        }
        let start = try require(params.startIdx)
        let end = try require(params.endIdx)
        if !(0...100_000_000).contains(start) { throw CalculationError.invalidStartIndex(start) }
        if end < start { throw CalculationError.invalidEndIndex(end) }
        let parameters = try request.fields.parameters(metadata)
        let named = Dictionary(uniqueKeysWithValues: zip(metadata.inputs.map(\.name), inputs))
        let clock = ContinuousClock()
        let began = clock.now
        let result = try context.calculate(identifier, inputs: named, parameters: parameters, range: start...end)
        let elapsed = (clock.now - began).components
        let nanoseconds = elapsed.seconds * 1_000_000_000 + elapsed.attoseconds / 1_000_000_000
        let outputs = try metadata.outputs.map { try require(result.values[$0.name]) }
        var response = try wireResult(offset: result.outputOffset, outputs: outputs, wantsHash: wantsHash)
        response["timing_ns"] = nanoseconds
        if replayFixture {
            let verdict = try rideAlong(
                context: context, binding: binding, fields: request.fields, metadata: metadata,
                inputs: inputs, options: parameters, end: end
            )
            response.merge(verdict) { _, ride in ride }
        }
        return response
    } catch let error as CalculationError {
        var response = try wireResult(offset: nil, outputs: [], wantsHash: wantsHash)
        response["retCode"] = retCode(error)
        return response
    }
}

private func wireResult(offset: Int?, outputs: [NumericSeries], wantsHash: Bool) throws -> [String: Any] {
    let counts = outputs.map { series in
        switch series {
        case let .integer(values): values.count
        case let .real(values): values.count
        }
    }
    let count = counts.first ?? 0
    guard counts.allSatisfy({ $0 == count }) else { throw ServerError.malformed }
    var response: [String: Any] = ["retCode": 0, "outBegIdx": offset ?? 0, "outNBElement": count]
    if wantsHash {
        response["out_hash"] = try outputHash(outputs)
        return response
    }
    var ranks: [String: Int] = [:]
    for output in outputs {
        let base: String
        let payload: Any
        switch output {
        case let .real(values): (base, payload) = ("outReal", HexSeries.encode(values))
        case let .integer(values): (base, payload) = ("outInteger", values)
        }
        let rank = ranks[base, default: 0]
        ranks[base] = rank + 1
        response[rank == 0 ? base : "\(base)\(rank)"] = payload
    }
    return response
}

// Hash the output series in metadata order using the pinned FNV-1a and finalizer.
private func outputHash(_ outputs: [NumericSeries]) throws -> String {
    var hash: UInt64 = 1_469_598_103_934_665_603
    func append<T: FixedWidthInteger>(_ word: T) {
        withUnsafeBytes(of: word.littleEndian) { bytes in
            for byte in bytes { hash = (hash ^ UInt64(byte)) &* 1_099_511_628_211 }
        }
    }
    for output in outputs {
        switch output {
        case let .real(values):
            for value in values { append(value.bitPattern) }
        case let .integer(values):
            for value in values { append(try require(Int32(exactly: value))) }
        }
    }
    hash ^= hash >> 33
    hash &*= 0xFF51AFD7ED558CCD
    hash ^= hash >> 33
    hash &*= 0xC4CEB9FE1A85EC53
    hash ^= hash >> 33
    return String(hash, radix: 16)
}

func verifyCatalogStream(_ identifier: String, _ request: Request, _ binding: StreamBinding) throws -> [String: Any] {
    // Match the C stream fixture across transitive child calculations.
    let stabilization = try wireStabilization(request.params.unstablePeriod ?? 0)
    let context = CalculationContext(stabilization: WireSettings.allUnstableSettings(stabilization))
    let metadata = try require(context.metadata(for: identifier))
    let count = try require(request.params.gen_n)
    let arguments = try request.params.corpusArguments()
    let parameters = try request.fields.parameters(metadata)
    let optionArguments = try metadata.parameters.map { parameter in
        switch try require(parameters[parameter.name]) {
        case let .integer(value): String(value)
        case let .real(value): String(value)
        }
    }
    let referenceArguments = [identifier] + arguments
    let settingsAndOptions = [String(request.params.unstablePeriod ?? 0)] + optionArguments
    let lookback: Int
    do {
        lookback = try context.lookback(identifier, parameters: parameters)
    } catch let error as CalculationError {
        guard case .invalidParameter = error,
              try runReference(referenceArguments + ["0"] + settingsAndOptions) == ["invalid parameters"]
        else { throw error }

        // The stream's typed enum cannot represent an out-of-list value.
        // Confirm that the same options also fail through dynamic batch.
        let inputs = Dictionary(uniqueKeysWithValues: metadata.inputs.map { series in
            let zero: NumericSeries = series.kind == .real ? .real([0]) : .integer([0])
            return (series.name, zero)
        })
        do {
            _ = try context.calculate(identifier, inputs: inputs, parameters: parameters)
        } catch let batchError as CalculationError where batchError == error {
            return ["retCode": retCode(error), "openRejects": 1, "ok": 1, "peek_ok": 1, "legs": 0]
        }
        throw ServerError.catalogMismatch("\(identifier) accepted options its stream rejects")
    }
    var checks = StreamChecks()
    let comparison = binding.comparison
    let settings = try streamFixtureSettings(identifier, customCandles: request.params.candleLegs == 1)
    for setting in settings {
        let context = CalculationContext(
            stabilization: WireSettings.allUnstableSettings(stabilization), candleSettings: setting.candles
        )
        let lookback = try context.lookback(identifier, parameters: parameters)
        for extra in [0, 17] {
            let lines = try runReference(
                referenceArguments + [String(extra)] + settingsAndOptions + setting.referenceArguments
            )
            let replay = try verifyBatchFixtures(
                lines, count: count, context: context, metadata: metadata,
                parameters: parameters, binding: binding, fields: request.fields, lookback: lookback
            )
            if replay.first == "short \(lookback)" { continue }
            let leg = try ReplayLeg(lines: replay, count: count, metadata: metadata)
            let expectedWarmup = lookback + 1 + extra
            guard leg.offset == lookback,
                  binding.checksBatchFixtures || leg.warmup == expectedWarmup else {
                throw ServerError.catalogMismatch("\(identifier) Lookback or warm-up offset")
            }
            let checked = try binding.replay(context, request.fields, leg, comparison)
            checks.fill = checks.fill && checked.fill
            checks.peek = checks.peek && checked.peek
            checks.range = checks.range && checked.range
            checks.values = checks.values && checked.values
            checks.legs += 1
            checks.bars += checked.bars
            checks.fillBars += checked.fillBars
        }
    }
    if checks.legs == 0 { return ["ok": 1, "peek_ok": 1, "legs": 0] }
    var response = checks.response
    response["beg"] = lookback
    response["nb"] = count - lookback
    return response
}

enum ComparisonLane {
    case exact
    case transcendental

    func matches(_ first: [Scalar], _ second: [Scalar]) -> Bool {
        guard first.count == second.count else { return false }
        return zip(first, second).allSatisfy { first, second in
            switch (first, second) {
            case let (.integer(a), .integer(b)): return a == b
            case let (.real(a), .real(b)):
                if a.bitPattern == b.bitPattern { return true }
                guard self == .transcendental else { return false }
                if !a.isFinite || !b.isFinite { return (a.isNaN && b.isNaN) || a == b }
                return abs(a - b) <= 1e-9 * max(1, abs(b))
            default: return false
            }
        }
    }
}

enum Scalar {
    case real(Double)
    case integer(Int)

    init(_ token: Substring, kind: NumericKind) throws {
        switch kind {
        case .real: self = .real(Double(bitPattern: try require(UInt64(token, radix: 16))))
        case .integer: self = .integer(try require(Int(token)))
        }
    }
}

extension NumericSeries {
    func realValues() throws -> [Double] {
        guard case let .real(values) = self else { throw ServerError.malformed }
        return values
    }

    func integerValues() throws -> [Int] {
        guard case let .integer(values) = self else { throw ServerError.malformed }
        return values
    }

    init(_ scalars: [Scalar], kind: NumericKind) throws {
        switch kind {
        case .real:
            self = .real(try scalars.map {
                guard case let .real(value) = $0 else { throw ServerError.malformed }
                return value
            })
        case .integer:
            self = .integer(try scalars.map {
                guard case let .integer(value) = $0 else { throw ServerError.malformed }
                return value
            })
        }
    }

    var scalars: [Scalar] {
        switch self {
        case let .real(values): values.map(Scalar.real)
        case let .integer(values): values.map(Scalar.integer)
        }
    }
}

struct ReplayLeg {
    let inputs: [NumericSeries]
    let offset: Int
    let produced: Int
    let warmup: Int
    let initial: [Scalar]
    let fill: [[Scalar]]
    let replay: [[Scalar]]

    init(lines: ArraySlice<Substring>, count: Int, metadata: FunctionMetadata) throws {
        guard lines.count == count + 1 else { throw ServerError.malformed }
        let outputKinds = metadata.outputs.map(\.kind)
        let inputKinds = metadata.inputs.map(\.kind)
        let header = try require(lines.first).split(separator: " ")
        guard header.count == 4 + outputKinds.count else { throw ServerError.malformed }
        let lookback = try require(Int(header[0]))
        let offset = try require(Int(header[1]))
        let produced = try require(Int(header[2]))
        let warmup = try require(Int(header[3]))
        guard 0 <= offset, offset == lookback, offset < warmup, warmup <= count,
              produced == count - offset else { throw ServerError.malformed }
        self.offset = offset
        self.produced = produced
        self.warmup = warmup
        initial = try zip(header.dropFirst(4), outputKinds).map(Scalar.init)
        var inputColumns = Array(repeating: [Scalar](), count: inputKinds.count)
        var fill: [[Scalar]] = []
        var replay: [[Scalar]] = []
        for (index, line) in lines.dropFirst().enumerated() {
            let tokens = line.split(separator: " ")
            let kinds = inputKinds + (index >= offset ? outputKinds : [])
                + (index >= warmup ? outputKinds + outputKinds + outputKinds : [])
            guard tokens.count == kinds.count else { throw ServerError.malformed }
            let values = try zip(tokens, kinds).map(Scalar.init)
            for column in inputColumns.indices { inputColumns[column].append(values[column]) }
            if index >= offset {
                fill.append(Array(values.dropFirst(inputKinds.count).prefix(outputKinds.count)))
            }
            if index >= warmup {
                replay.append(Array(values.dropFirst(inputKinds.count + outputKinds.count)))
            }
        }
        inputs = try zip(inputColumns, inputKinds).map(NumericSeries.init)
        self.fill = fill
        self.replay = replay
    }

    func checkShortHistory(_ open: () throws -> Void) throws {
        do {
            try open()
            throw ServerError.catalogMismatch("stream opened without sufficient history")
        } catch let error as CalculationError {
            guard error == .insufficientHistory(required: offset + 1, actual: offset) else { throw error }
        }
    }

    func verify<Stream, Value>(
        stream initialStream: Stream, filled: Stream, fillOffset: Int?, fillValues: [NumericSeries],
        comparison: ComparisonLane, outputRange: (Stream) -> ClosedRange<Int>, value: (Value) -> [Scalar],
        lastValue: (Stream) -> Value, peek: (Stream, Int) throws -> Value,
        update: (inout Stream, Int) throws -> Value,
        rejections: [(series: String, peek: (Stream, Int, Double) throws -> Void,
                      update: (inout Stream, Int, Double) throws -> Void)]
    ) throws -> StreamChecks {
        var stream = initialStream
        var copy = initialStream
        var checks = StreamChecks()
        let columns = fillValues.map(\.scalars)
        let width = initial.count
        checks.fill = fillOffset == offset && columns.count == width
            && columns.allSatisfy { $0.count == produced }
            && fill.indices.allSatisfy { row in comparison.matches(columns.map { $0[row] }, fill[row]) }
        checks.range = outputRange(stream) == offset...(warmup - 1)
            && outputRange(filled) == offset...(offset + produced - 1)
        let final = try require(fill.last)
        checks.values = comparison.matches(value(lastValue(stream)), initial)
            && comparison.matches(value(lastValue(filled)), final)
        let exact = ComparisonLane.exact
        for rejection in rejections where !replay.isEmpty {
            let expected = CalculationError.nonFiniteInput(series: rejection.series, index: warmup)
            for invalid in [Double.nan, .infinity, -.infinity] {
                do {
                    try rejection.peek(stream, warmup, invalid)
                    throw ServerError.catalogMismatch("peek accepted a non-finite observation")
                } catch let error as CalculationError where error == expected {}
                do {
                    try rejection.update(&stream, warmup, invalid)
                    throw ServerError.catalogMismatch("update accepted a non-finite observation")
                } catch let error as CalculationError where error == expected {}
                checks.range = checks.range && outputRange(stream) == outputRange(copy)
                checks.values = checks.values && exact.matches(value(lastValue(stream)), value(lastValue(copy)))
            }
        }
        for (row, oracle) in replay.enumerated() {
            let index = warmup + row
            let first = try value(peek(stream, index))
            let forming = try value(peek(stream, index - 1))
            let repeated = try value(peek(stream, index))
            let prior = value(lastValue(stream))
            let updated = try value(update(&stream, index))
            let copied = try value(update(&copy, index))
            checks.peek = checks.peek && comparison.matches(first, Array(oracle.prefix(width)))
                && comparison.matches(forming, Array(oracle.dropFirst(width).prefix(width)))
                && exact.matches(repeated, first) && exact.matches(first, updated)
            checks.values = checks.values && comparison.matches(prior, fill[index - 1 - offset])
                && comparison.matches(updated, Array(oracle.suffix(width)))
                && comparison.matches(updated, fill[index - offset])
                && exact.matches(updated, copied) && exact.matches(updated, value(lastValue(stream)))
            checks.range = checks.range && outputRange(stream) == offset...index
        }
        checks.bars = replay.count
        checks.fillBars = produced
        return checks
    }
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
