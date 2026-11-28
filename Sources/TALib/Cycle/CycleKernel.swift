protocol CycleKernel: Sendable {
    associatedtype Value
    var lookback: Int { get }
    mutating func update(inReal: Double, index: Int) -> Value?
}

extension CycleKernel {
    func peek(inReal: Double, index: Int) -> Value {
        var copy = self
        return copy.update(inReal: inReal, index: index)!
    }

    /// Recursive batch seeds begin at the lookback of the requested first output.
    mutating func replay(_ input: [Double], range: ClosedRange<Int>, emit: (Value) -> Void) {
        let seed = range.lowerBound - lookback
        for index in seed...range.upperBound {
            if let value = update(inReal: input[index], index: index - seed) {
                emit(value)
            }
        }
    }

    mutating func replay(_ input: [Double], range: ClosedRange<Int>) -> [Value] {
        var values: [Value] = []
        values.reserveCapacity(range.count)
        replay(input, range: range) { values.append($0) }
        return values
    }
}
