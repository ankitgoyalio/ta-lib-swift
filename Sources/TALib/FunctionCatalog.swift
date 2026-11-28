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

    private static let definitions: [FunctionDefinition] = [.sma]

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

extension FunctionDefinition {
    static let sma = FunctionDefinition(
        metadata: FunctionMetadata(
            identifier: "SMA",
            group: "Overlap Studies",
            name: "Simple Moving Average",
            inputs: [SeriesMetadata(name: "inReal", kind: .real)],
            parameters: [
                ParameterMetadata(
                    name: "optInTimePeriod", displayName: "Time Period",
                    defaultValue: .integer(30), bounds: .integer(1...100_000)
                ),
            ],
            outputs: [SeriesMetadata(name: "outReal", kind: .real)],
            supportsStreaming: true
        )
    ) { context, inputs, parameters, range in
        guard case let .real(input) = inputs["inReal"] else {
            throw CalculationError.invalidInput(name: "inReal")
        }
        guard case let .integer(period) = parameters["optInTimePeriod"] ?? .integer(30) else {
            throw CalculationError.invalidParameter(name: "optInTimePeriod")
        }
        let result = try context.sma(input, period: period, range: range)
        return BatchResult(outputOffset: result.outputOffset, values: ["outReal": .real(result.values)])
    }
}
