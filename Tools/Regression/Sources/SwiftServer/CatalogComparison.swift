import Foundation
import TALib

struct StreamBinding: Sendable {
    var unstableFunction: UnstableFunction? = nil
    var additionalUnstableFunctions: [UnstableFunction] = []
    var inputAliases: [String: String] = [:]
    let comparison: ComparisonLane
    let lookback: @Sendable (CalculationContext, WireFields) throws -> Int
    var candleDisplayShift: (@Sendable (CalculationContext, WireFields) throws -> Int)? = nil
    let replay: @Sendable (CalculationContext, WireFields, ReplayLeg, ComparisonLane) throws -> StreamChecks

    func context(for params: Parameters) throws -> CalculationContext {
        try params.calculationContext(
            stabilizationFunction: unstableFunction, additionalStabilizationFunctions: additionalUnstableFunctions
        )
    }
}

func catalogBatch(_ identifier: String, _ request: Request, _ binding: StreamBinding) throws -> [String: Any] {
    let context = try binding.context(for: request.params)
    let metadata = try require(context.metadata(for: identifier))
    let start = try require(request.params.startIdx)
    let end = try require(request.params.endIdx)
    let inputs: [String: NumericSeries] = try Dictionary(uniqueKeysWithValues: metadata.inputs.map { series in
        (series.name, try request.fields.series(series, alias: binding.inputAliases[series.name]))
    })
    let parameters = try request.fields.parameters(metadata)
    do {
        if !(0...100_000_000).contains(start) { throw CalculationError.invalidStartIndex(start) }
        if end < start { throw CalculationError.invalidEndIndex(end) }
        let clock = ContinuousClock()
        let began = clock.now
        let result = try context.calculate(identifier, inputs: inputs, parameters: parameters, range: start...end)
        let elapsed = (clock.now - began).components
        let nanoseconds = elapsed.seconds * 1_000_000_000 + elapsed.attoseconds / 1_000_000_000
        var response: [String: Any] = [
            "retCode": 0, "outBegIdx": result.outputOffset ?? 0, "outNBElement": 0, "timing_ns": nanoseconds,
        ]
        var ranks: [String: Int] = [:]
        for output in metadata.outputs {
            let base = output.kind == .integer ? "outInteger" : "outReal"
            let rank = ranks[base, default: 0]
            ranks[base] = rank + 1
            let field = rank == 0 ? base : "\(base)\(rank)"
            switch try require(result.values[output.name]) {
            case let .real(values):
                response[field] = HexSeries.encode(values)
                response["outNBElement"] = values.count
            case let .integer(values):
                response[field] = values
                response["outNBElement"] = values.count
            }
        }
        return response
    } catch let error as CalculationError {
        return ["retCode": retCode(error), "outBegIdx": 0, "outNBElement": 0]
    }
}

func verifyCatalogStream(_ identifier: String, _ request: Request, _ binding: StreamBinding) throws -> [String: Any] {
    let context = try binding.context(for: request.params)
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
        lookback = try binding.lookback(context, request.fields)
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
    for extra in [0, 17] {
        let lines = try runReference(
            referenceArguments + [String(extra)] + settingsAndOptions
        )
        if lines.first == "short \(lookback)" { continue }
        let leg = try ReplayLeg(lines: lines, count: count, metadata: metadata)
        guard leg.offset == lookback, leg.warmup == lookback + 1 + extra else {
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

    init(lines: [Substring], count: Int, metadata: FunctionMetadata) throws {
        guard lines.count == count + 1 else { throw ServerError.malformed }
        let outputKinds = metadata.outputs.map(\.kind)
        let inputKinds = metadata.inputs.map(\.kind)
        let header = lines[0].split(separator: " ")
        guard header.count == 4 + outputKinds.count else { throw ServerError.malformed }
        let lookback = try require(Int(header[0]))
        let offset = try require(Int(header[1]))
        let produced = try require(Int(header[2]))
        let warmup = try require(Int(header[3]))
        guard 0 <= offset, offset == lookback, offset < warmup, warmup < count,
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
        rejection: (series: String, update: (inout Stream, Int) throws -> Void)? = nil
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
        if let rejection {
            do {
                try rejection.update(&stream, warmup)
                throw ServerError.catalogMismatch("stream accepted a non-finite observation")
            } catch let error as CalculationError {
                guard error == .nonFiniteInput(series: rejection.series, index: warmup) else { throw error }
            }
            checks.range = checks.range && outputRange(stream) == outputRange(copy)
            checks.values = checks.values && exact.matches(value(lastValue(stream)), value(lastValue(copy)))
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
