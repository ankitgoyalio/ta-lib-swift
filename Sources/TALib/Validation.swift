enum Validation {
    // TA_INDEX_MAX in the pinned reference.
    static let maxIndex = 100_000_000

    /// Resolve a range using the first declared input as the index reference.
    /// Explicit ranges allow other inputs to contain a different number of trailing observations.
    static func batchRange(
        _ range: ClosedRange<Int>?,
        inputCount: Int,
        otherInputs: [(name: String, count: Int)] = []
    ) throws -> ClosedRange<Int>? {
        if let range {
            guard (0...maxIndex).contains(range.lowerBound) else {
                throw CalculationError.invalidStartIndex(range.lowerBound)
            }
            guard range.upperBound <= maxIndex, range.upperBound < inputCount else {
                throw CalculationError.invalidEndIndex(range.upperBound)
            }
            for input in otherInputs where input.count <= range.upperBound {
                throw CalculationError.misalignedInput(
                    series: input.name, expectedCount: range.upperBound + 1, actualCount: input.count
                )
            }
            return range
        }
        for input in otherInputs where input.count != inputCount {
            throw CalculationError.misalignedInput(
                series: input.name, expectedCount: inputCount, actualCount: input.count
            )
        }
        guard inputCount > 0 else { return nil }
        let end = inputCount - 1
        guard end <= maxIndex else { throw CalculationError.invalidEndIndex(end) }
        return 0...end
    }

    static func finite(_ values: [Double], series: String) throws {
        if let index = values.firstIndex(where: { !$0.isFinite }) {
            throw CalculationError.nonFiniteInput(series: series, index: index)
        }
    }

    static func finite(_ value: Double, series: String, index: Int) throws {
        guard value.isFinite else {
            throw CalculationError.nonFiniteInput(series: series, index: index)
        }
    }

    static func nextObservation(_ value: Double, series: String, index: Int) throws {
        guard index <= maxIndex else { throw CalculationError.invalidEndIndex(index) }
        try finite(value, series: series, index: index)
    }

    static func history(count: Int, lookback: Int) throws {
        guard count > lookback else {
            throw CalculationError.insufficientHistory(required: lookback + 1, actual: count)
        }
        guard count - 1 <= maxIndex else {
            throw CalculationError.invalidEndIndex(count - 1)
        }
    }

    static func integer(_ value: Int, named name: String, in bounds: ClosedRange<Int>) throws -> Int {
        guard bounds.contains(value) else { throw CalculationError.invalidParameter(name: name) }
        return value
    }
}

extension Validation {
    static func real(_ value: Double, named name: String, in bounds: ClosedRange<Double>) throws -> Double {
        guard value.isFinite, bounds.contains(value) else {
            throw CalculationError.invalidParameter(name: name)
        }
        return value
    }
}
