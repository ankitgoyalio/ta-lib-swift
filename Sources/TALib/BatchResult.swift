/// Values compacted into their computed series, aligned by one index in the input.
public struct BatchResult<Values: Sendable>: Sendable {
    /// The index of the first result in the original input, or nil for empty results.
    public let outputOffset: Int?
    public let values: Values

    init(outputOffset: Int?, values: Values) {
        self.outputOffset = outputOffset
        self.values = values
    }
}

extension BatchResult: Equatable where Values: Equatable {}
