typealias NamedInputs = [String: NumericSeries]
typealias NamedParameters = [String: ParameterValue]
typealias NamedResult = BatchResult<[String: NumericSeries]>

struct FunctionDefinition: Sendable {
    let metadata: FunctionMetadata
    let query: @Sendable (CalculationContext, NamedParameters, Int?) throws -> Int
    let calculate: @Sendable (
        CalculationContext, NamedInputs, NamedParameters, ClosedRange<Int>?
    ) throws -> NamedResult
}

extension CalculationContext {
    /// The metadata of every function available in this package.
    public static let functions = definitions.map(\.metadata)

    private static let definitions: [FunctionDefinition] = FunctionDefinition.catalog

    /// Find a TA Function by exact upstream identifier, such as `SMA`.
    public func metadata(for identifier: String) -> FunctionMetadata? {
        Self.definitions.first { $0.metadata.identifier == identifier }?.metadata
    }

    /// Return the Lookback for a TA Function using its upstream parameter names.
    public func lookback(
        _ identifier: String, parameters: [String: ParameterValue] = [:]
    ) throws -> Int {
        let definition = try Self.definition(for: identifier)
        try Self.validateParameterNames(parameters, for: definition.metadata)
        return try definition.query(self, parameters, nil)
    }

    /// Return the Display Shift for a named output, in observations relative to its calculation.
    public func displayShift(
        _ identifier: String, output: String, parameters: [String: ParameterValue] = [:]
    ) throws -> Int {
        let definition = try Self.definition(for: identifier)
        guard let index = definition.metadata.outputs.firstIndex(where: { $0.name == output }) else {
            throw CalculationError.invalidOutput(name: output)
        }
        try Self.validateParameterNames(parameters, for: definition.metadata)
        return try definition.query(self, parameters, index)
    }

    /// Evaluate a TA Function using its upstream input, parameter and output names.
    public func calculate(
        _ identifier: String,
        inputs: [String: NumericSeries],
        parameters: [String: ParameterValue] = [:],
        range: ClosedRange<Int>? = nil
    ) throws -> BatchResult<[String: NumericSeries]> {
        let definition = try Self.definition(for: identifier)
        let inputNames = Set(definition.metadata.inputs.map(\.name))
        if let extra = inputs.keys.sorted().first(where: { !inputNames.contains($0) }) {
            throw CalculationError.invalidInput(name: extra)
        }
        try Self.validateParameterNames(parameters, for: definition.metadata)
        return try definition.calculate(self, inputs, parameters, range)
    }

    private static func definition(for identifier: String) throws -> FunctionDefinition {
        guard let definition = definitions.first(where: { $0.metadata.identifier == identifier }) else {
            throw CalculationError.unknownFunction(identifier)
        }
        return definition
    }

    private static func validateParameterNames(_ parameters: NamedParameters, for metadata: FunctionMetadata) throws {
        let parameterNames = Set(metadata.parameters.map(\.name))
        if let extra = parameters.keys.sorted().first(where: { !parameterNames.contains($0) }) {
            throw CalculationError.invalidParameter(name: extra)
        }
    }
}
