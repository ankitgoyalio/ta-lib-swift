import TALib

func reconcileCatalog(_ manifest: [String]) throws -> [String: Any] {
    let expected = try runReference(["catalog"]).map(String.init).sorted()
    guard expected.count == 237, Set(expected).count == expected.count else {
        throw ServerError.catalogMismatch("expected 237 unique pinned C identifiers, got \(expected.count)")
    }
    let functions = CalculationContext.functions
    let swift = functions.map(\.identifier)
    for (source, names) in [("Swift", swift), ("manifest", manifest), ("stream adapters", Array(streamRegistration.keys))] {
        guard names.sorted() == expected else {
            let missing = Set(expected).subtracting(names).sorted()
            let extra = Set(names).subtracting(expected).sorted()
            throw ServerError.catalogMismatch("\(source): \(names.count) entries, missing \(missing), unexpected \(extra)")
        }
    }
    let context = CalculationContext.default
    for metadata in functions {
        let comparison = try verifyCatalogMetadata(metadata.identifier)
        guard comparison["retCode"] as? Int == 0 else { return comparison }

        let inputs = Dictionary(uniqueKeysWithValues: metadata.inputs.map { input in
            (input.name, input.kind == .real ? NumericSeries.real([]) : .integer([]))
        })
        let batch = try context.calculate(metadata.identifier, inputs: inputs)
        let expectedOutputs = Dictionary(uniqueKeysWithValues: metadata.outputs.map { output in
            (output.name, output.kind == .real ? NumericSeries.real([]) : .integer([]))
        })
        guard batch.outputOffset == nil, batch.values == expectedOutputs else {
            throw ServerError.catalogMismatch("\(metadata.identifier) dynamic batch defaults or output names")
        }
    }
    return ["retCode": 0, "functions": functions.count, "streams": functions.filter(\.supportsStreaming).count]
}

func verifyCatalogMetadata(_ identifier: String) throws -> [String: Any] {
    let context = CalculationContext.default
    let metadata = try require(context.metadata(for: identifier))
    guard CalculationContext.functions.filter({ $0.identifier == identifier }) == [metadata] else {
        throw ServerError.catalogMismatch("\(identifier) package discovery")
    }

    let expected = try runReference(["metadata", identifier]).map(String.init)
    var actual = [line([metadata.identifier, metadata.group, metadata.name, metadata.supportsStreaming ? "1" : "0"])]
    actual.append(line(["lookback", String(try context.lookback(identifier))]))
    actual += metadata.inputs.map { line(["input", $0.kind.rawValue, $0.name]) }
    actual += try metadata.parameters.map { parameter in
        let labels = [parameter.name, parameter.displayName]
        switch (parameter.defaultValue, parameter.bounds) {
        case let (.integer(value), .integer(range)):
            return line(["option", "integer"] + labels + [value, range.lowerBound, range.upperBound].map(String.init))
        case let (.integer(value), .integerList(choices)):
            return line(["option", "integerList"] + labels + [String(value)] +
                choices.flatMap { [String($0.value), $0.name] })
        case let (.real(value), .real(range)):
            return line(["option", "real"] + labels + [value, range.lowerBound, range.upperBound].map { HexSeries.encode([$0]) })
        default:
            throw ServerError.malformed
        }
    }
    actual += try metadata.outputs.map {
        let shift = try context.displayShift(identifier, output: $0.name)
        return line(["output", $0.kind.rawValue, $0.name, $0.supportsDisplayShift ? "1" : "0", String(shift)])
    }
    guard expected == actual else {
        return ["retCode": 2, "identifier": identifier, "reference": expected, "swift": actual]
    }
    return ["retCode": 0, "identifier": identifier]
}

private func line(_ values: [String]) -> String {
    values.joined(separator: "\t")
}
