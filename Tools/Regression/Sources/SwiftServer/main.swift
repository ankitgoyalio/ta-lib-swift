import Foundation
import TALib

// The C driver writes one JSON request per line and looks for compact keys.
let decoder = JSONDecoder()
let context = CalculationContext.default
let reference = URL(fileURLWithPath: CommandLine.arguments[0])
    .deletingLastPathComponent().appendingPathComponent("ta_swift_reference")

while let line = readLine() {
    do {
        let request = try decoder.decode(Request.self, from: Data(line.utf8))
        let response = try dispatch(request)
        let data = try JSONSerialization.data(withJSONObject: response, options: [.sortedKeys])
        print(String(decoding: data, as: UTF8.self))
    } catch {
        let data = try JSONSerialization.data(withJSONObject: ["error": String(describing: error)])
        print(String(decoding: data, as: UTF8.self))
    }
    fflush(nil)
}

func dispatch(_ request: Request) throws -> [String: Any] {
    let params = request.params
    switch request.method {
    case "TA_GetRuntimeInfo":
        let keys = ["vmath.transcendental", "count.initialize", "count.shutdown"]
        return ["retCode": keys.contains(params.key ?? "") ? 0 : 2, "value": 0]
    case "TA_SMA":
        return try batch(params)
    case "TA_EMA":
        return try batch(params, identifier: "EMA", using: emaContext(stabilization: params.unstablePeriod ?? 0))
    case "TA_MACD":
        return try batchMACD(params)
    case "TA_CDLDOJI":
        return try batchCDLDOJI(params)
    case "abstract_get_lookback":
        if params.funcName == "CDLDOJI" {
            let context = try params.calculationContext()
            return ["retCode": 0, "lookback": context.cdldojiLookback(), "displayShift": context.cdldojiDisplayShift()]
        }
        if params.funcName == "MACD" { return try lookbackMACD(params) }
        if let identifier = params.funcName, let binding = streamRegistration[identifier] {
            do {
                let context = try binding.context(for: params)
                var response = ["retCode": 0, "lookback": try binding.lookback(context, request.fields)]
                if let candleDisplayShift = binding.candleDisplayShift {
                    response["displayShift"] = try candleDisplayShift(context, request.fields)
                }
                return response
            } catch let error as CalculationError {
                return ["retCode": retCode(error), "lookback": -1]
            }
        }
        return try lookback(params)
    case "catalog_metadata":
        return try verifyCatalogMetadata(require(params.funcName))
    case "candle_scenario_stream":
        return try verifyCandleScenario(request)
    case "fuzz_in_hash":
        return ["in_hash": try runReference(["hash"] + params.corpusArguments()).first ?? ""]
    case "stream_verify":
        switch params.funcName {
        case "TA_SMA": return try verifySMA(params)
        case "TA_EMA": return try verifyEMA(params)
        case "TA_MACD": return try verifyMACD(params)
        case "TA_CDLDOJI": return try verifyCDLDOJI(params)
        default:
            if let function = params.funcName, function.hasPrefix("TA_") {
                let identifier = String(function.dropFirst(3))
                if let binding = streamRegistration[identifier] {
                    return try verifyCatalogStream(identifier, request, binding)
                }
            }
            return ["error": "not_streamable"]
        }
    default:
        if request.method.hasPrefix("TA_") {
            let identifier = String(request.method.dropFirst(3))
            if let binding = streamRegistration[identifier] {
                return try catalogBatch(identifier, request, binding)
            }
        }
        throw ServerError.unsupported
    }
}

func smaPeriod(_ params: Parameters) throws -> Int {
    try timePeriod(params, for: "SMA")
}

func timePeriod(_ params: Parameters, for identifier: String) throws -> Int {
    if let period = params.optInTimePeriod, period != Int(Int32.min) { return period }
    let metadata = try require(context.metadata(for: identifier))
    guard let value = metadata.parameters.first?.defaultValue, case let .integer(period) = value else {
        throw ServerError.malformed
    }
    return period
}

func lookback(_ params: Parameters) throws -> [String: Any] {
    let identifier = try require(params.funcName)
    let period = try timePeriod(params, for: identifier)
    do {
        let lookback: Int
        switch identifier {
        case "SMA": lookback = try context.smaLookback(period: period)
        case "EMA":
            let configured = try emaContext(stabilization: params.unstablePeriod ?? 0)
            lookback = try configured.emaLookback(period: period)
        default: throw ServerError.unsupported
        }
        return ["retCode": 0, "lookback": lookback]
    } catch let error as CalculationError {
        return ["retCode": retCode(error), "lookback": -1]
    }
}

func batch(
    _ params: Parameters, identifier: String = "SMA", using calculationContext: CalculationContext = .default
) throws -> [String: Any] {
    let start = try require(params.startIdx)
    let end = try require(params.endIdx)
    let input = try require(params.inReal).values
    let period = try timePeriod(params, for: identifier)
    do {
        // C's wire format can represent a reversed interval, which cannot be
        // represented as a Swift ClosedRange.
        if end < start {
            if start < 0 { throw CalculationError.invalidStartIndex(start) }
            throw CalculationError.invalidEndIndex(end)
        }
        let clock = ContinuousClock()
        let began = clock.now
        let result = try calculationContext.calculate(
            identifier, inputs: ["inReal": .real(input)],
            parameters: ["optInTimePeriod": .integer(period)], range: start...end
        )
        let elapsed = (clock.now - began).components
        let nanoseconds = elapsed.seconds * 1_000_000_000 + elapsed.attoseconds / 1_000_000_000
        guard case let .real(values) = result.values["outReal"] else { throw ServerError.malformed }
        return ["retCode": 0, "outBegIdx": result.outputOffset ?? 0,
                "outNBElement": values.count, "outReal": HexSeries.encode(values),
                "timing_ns": nanoseconds]
    } catch let error as CalculationError {
        return ["retCode": retCode(error), "outBegIdx": 0, "outNBElement": 0, "outReal": ""]
    }
}

func retCode(_ error: CalculationError) -> Int {
    switch error {
    case .invalidStartIndex: 12
    case .invalidEndIndex: 13
    case .insufficientHistory: 17
    default: 2
    }
}
