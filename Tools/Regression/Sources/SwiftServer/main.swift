import Foundation
import TALib

// The C driver writes one JSON request per line and looks for compact keys.
let decoder = JSONDecoder()
let context = CalculationContext.default
var wireSettings = WireSettings()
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

@MainActor
func dispatch(_ request: Request) throws -> [String: Any] {
    let params = request.params
    switch request.method {
    case "TA_GetRuntimeInfo":
        let keys = ["vmath.transcendental", "count.initialize", "count.shutdown"]
        return ["retCode": keys.contains(params.key ?? "") ? 0 : 2, "value": 0]
    case "set_unstable_period", "set_candle_settings", "restore_candle_default_settings":
        try wireSettings.apply(request)
        return ["retCode": 0]
    case "abstract_get_lookback":
        let binding = try require(streamRegistration[try require(params.funcName)])
        do {
            let context = try wireSettings.context(for: params, binding: binding)
            var response = ["retCode": 0, "lookback": try binding.lookback(context, request.fields)]
            if let candleDisplayShift = binding.candleDisplayShift {
                response["displayShift"] = try candleDisplayShift(context, request.fields)
            }
            return response
        } catch let error as CalculationError {
            return ["retCode": retCode(error), "lookback": -1]
        }
    case "shared_behavior":
        return try verifySharedBehavior()
    case "catalog_reconcile":
        return try reconcileCatalog(require(params.functions))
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
                let context = try wireSettings.context(for: params, binding: binding)
                return try catalogBatch(
                    identifier, request, binding, using: context,
                    replayFixture: wireSettings.usesSynchronizedSettings
                )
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

func retCode(_ error: CalculationError) -> Int {
    switch error {
    case .invalidStartIndex: 12
    case .invalidEndIndex: 13
    case .insufficientHistory: 17
    default: 2
    }
}
