import TALib

func verifyCatalogMetadata(_ identifier: String) throws -> [String: Any] {
    let metadata = try require(CalculationContext.default.metadata(for: identifier))
    guard CalculationContext.functions.filter({ $0.identifier == identifier }) == [metadata] else {
        throw ServerError.catalogMismatch("\(identifier) package discovery")
    }

    let expected = try runReference(["metadata", identifier]).map(String.init)
    var actual = [line([metadata.identifier, metadata.group, metadata.name, metadata.supportsStreaming ? "1" : "0"])]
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
    actual += metadata.outputs.map { line(["output", $0.kind.rawValue, $0.name, $0.supportsDisplayShift ? "1" : "0"]) }
    guard expected == actual else {
        return ["retCode": 2, "identifier": identifier, "reference": expected, "swift": actual]
    }
    return ["retCode": 0, "identifier": identifier]
}

private func line(_ values: [String]) -> String {
    values.joined(separator: "\t")
}
