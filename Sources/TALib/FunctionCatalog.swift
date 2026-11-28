typealias NamedInputs = [String: NumericSeries]
typealias NamedParameters = [String: ParameterValue]
typealias NamedResult = BatchResult<[String: NumericSeries]>

struct FunctionDefinition: Sendable {
    let metadata: FunctionMetadata
    let calculate: @Sendable (
        CalculationContext, NamedInputs, NamedParameters, ClosedRange<Int>?
    ) throws -> NamedResult
}

extension CalculationContext {
    /// The metadata of every function available in this package.
    public static let functions = definitions.map(\.metadata)

    private static let definitions: [FunctionDefinition] = [.sma, .ema, .cdldoji, .macd]

    /// Find a TA Function by exact upstream identifier, such as `SMA`.
    public func metadata(for identifier: String) -> FunctionMetadata? {
        Self.definitions.first { $0.metadata.identifier == identifier }?.metadata
    }

    /// Evaluate a TA Function using its upstream input, parameter and output names.
    public func calculate(
        _ identifier: String,
        inputs: [String: NumericSeries],
        parameters: [String: ParameterValue] = [:],
        range: ClosedRange<Int>? = nil
    ) throws -> BatchResult<[String: NumericSeries]> {
        guard let definition = Self.definitions.first(where: { $0.metadata.identifier == identifier }) else {
            throw CalculationError.unknownFunction(identifier)
        }
        let inputNames = Set(definition.metadata.inputs.map(\.name))
        if let extra = inputs.keys.sorted().first(where: { !inputNames.contains($0) }) {
            throw CalculationError.invalidInput(name: extra)
        }
        let parameterNames = Set(definition.metadata.parameters.map(\.name))
        if let extra = parameters.keys.sorted().first(where: { !parameterNames.contains($0) }) {
            throw CalculationError.invalidParameter(name: extra)
        }
        return try definition.calculate(self, inputs, parameters, range)
    }
}
