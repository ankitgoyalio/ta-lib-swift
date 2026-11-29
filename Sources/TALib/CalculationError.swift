/// A validation error from a TA Function.
public enum CalculationError: Error, Equatable, Sendable {
    case invalidParameter(name: String)
    case invalidStartIndex(Int)
    case invalidEndIndex(Int)
    case misalignedInput(series: String, expectedCount: Int, actualCount: Int)
    case nonFiniteInput(series: String, index: Int)
    case insufficientHistory(required: Int, actual: Int)
    case unknownFunction(String)
    case invalidInput(name: String)
    case invalidOutput(name: String)
}
