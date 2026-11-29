public enum NumericKind: String, Equatable, Sendable {
    case real
    case integer
}

/// A named series supplied to or returned by a dynamic calculation.
public enum NumericSeries: Equatable, Sendable {
    case real([Double])
    case integer([Int])
}

/// A named parameter supplied to a dynamic calculation.
public enum ParameterValue: Equatable, Sendable {
    case real(Double)
    case integer(Int)
}

public struct IntegerParameterChoice: Equatable, Sendable {
    public let value: Int
    public let name: String
}

public enum ParameterBounds: Equatable, Sendable {
    case real(ClosedRange<Double>)
    case integer(ClosedRange<Int>)
    case integerList([IntegerParameterChoice])
}

public struct SeriesMetadata: Equatable, Sendable {
    public let name: String
    public let kind: NumericKind
    public let supportsDisplayShift: Bool

    init(name: String, kind: NumericKind, supportsDisplayShift: Bool = false) {
        self.name = name
        self.kind = kind
        self.supportsDisplayShift = supportsDisplayShift
    }
}

public struct ParameterMetadata: Equatable, Sendable {
    public let name: String
    public let displayName: String
    public let defaultValue: ParameterValue
    public let bounds: ParameterBounds
}

/// The description of a TA Function as published by the reference catalog.
public struct FunctionMetadata: Equatable, Sendable {
    public let identifier: String
    public let group: String
    public let name: String
    public let inputs: [SeriesMetadata]
    public let parameters: [ParameterMetadata]
    public let outputs: [SeriesMetadata]
    public let supportsStreaming: Bool
}
