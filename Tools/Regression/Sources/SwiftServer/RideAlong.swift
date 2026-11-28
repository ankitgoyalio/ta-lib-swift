import TALib

enum StreamOperation {
    case open
    case fill
    case updates(first: Int, count: Int)
}

func collectUpdates(
    start: Int, count: Int, initial: [Scalar], update: (Int) throws -> [Scalar]
) throws -> [NumericSeries] {
    var columns = initial.map { [$0] }
    for index in (start + 1)..<count {
        let row = try update(index)
        for column in columns.indices { columns[column].append(row[column]) }
    }
    return try zip(initial, columns).map { initial, column in
        let kind: NumericKind = switch initial {
        case .integer: .integer
        case .real: .real
        }
        return try NumericSeries(column, kind: kind)
    }
}

/// Replay the direct C fixture's own tape through the public Swift stream.
/// Batch and both warm-up paths must start at the same Lookback.
func rideAlong(
    context: CalculationContext, binding: StreamBinding, fields: WireFields,
    metadata: FunctionMetadata, inputs: [NumericSeries], options: [String: ParameterValue], end: Int
) throws -> [String: Int] {
    let lookback = try context.lookback(metadata.identifier, parameters: options)
    let count = min(end + 1, 2 * lookback + 10)
    guard count > lookback + 1, count <= 4_096 else { return [:] }
    let prefix: [NumericSeries] = inputs.map { series in
        switch series {
        case let .integer(values): .integer(Array(values.prefix(count)))
        case let .real(values): .real(Array(values.prefix(count)))
        }
    }
    let named = Dictionary(uniqueKeysWithValues: zip(metadata.inputs.map(\.name), prefix))
    let batch = try context.calculate(metadata.identifier, inputs: named, parameters: options)
    let oracle = try metadata.outputs.map { try require(batch.values[$0.name]).scalars }
    let produced = count - lookback
    guard batch.outputOffset == lookback, oracle.allSatisfy({ $0.count == produced }) else {
        throw ServerError.catalogMismatch("\(metadata.identifier) hand-written fixture Batch alignment")
    }
    var verdict = ["ride_ok": 1, "ride_m": count, "ride_lb": lookback]
    for (leg, operation, field) in [
        (1, StreamOperation.updates(first: lookback, count: count), "ride_open_bars"),
        (2, .fill, "ride_fill_bars"),
    ] {
        let (offset, outputs) = try binding.open(context, fields, prefix, operation)
        guard offset == lookback, outputs.count == oracle.count else {
            throw ServerError.catalogMismatch("\(metadata.identifier) hand-written fixture stream alignment, leg \(leg)")
        }
        for (output, (series, expected)) in zip(outputs, oracle).enumerated() {
            let actual = series.scalars
            guard actual.count == expected.count else { throw ServerError.malformed }
            for (index, pair) in zip(expected, actual).enumerated() where !matchesAcrossTiers(pair.0, pair.1) {
                throw ServerError.catalogMismatch(
                    "\(metadata.identifier) hand-written fixture stream leg \(leg), output \(output), bar \(lookback + index): \(pair.0) vs \(pair.1)"
                )
            }
        }
        verdict[field] = produced
    }
    return verdict
}

private func matchesAcrossTiers(_ first: Scalar, _ second: Scalar) -> Bool {
    switch (first, second) {
    case let (.integer(a), .integer(b)): a == b
    case let (.real(a), .real(b)):
        // The pinned same-backend rule permits signed-zero and NaN payload differences.
        a.bitPattern == b.bitPattern || (a == 0 && b == 0) || (a.isNaN && b.isNaN)
    default: false
    }
}
