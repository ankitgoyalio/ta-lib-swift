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
    case "abstract_get_lookback", "abstract_get_display_shift":
        let identifier = try require(params.funcName)
        let binding = try require(streamRegistration[identifier])
        let metadata = try require(context.metadata(for: identifier))
        do {
            let context = try wireSettings.context(for: params, binding: binding)
            let parameters = try request.fields.parameters(metadata)
            if request.method == "abstract_get_display_shift" {
                let index = params.outputIdx ?? 0
                guard metadata.outputs.indices.contains(index) else {
                    throw CalculationError.invalidOutput(name: String(index))
                }
                let shift = try context.displayShift(identifier, output: metadata.outputs[index].name, parameters: parameters)
                return ["retCode": 0, "displayShift": shift]
            }
            var response = ["retCode": 0, "lookback": try context.lookback(identifier, parameters: parameters)]
            if identifier.hasPrefix("CDL"), let output = metadata.outputs.first {
                response["displayShift"] = try context.displayShift(identifier, output: output.name, parameters: parameters)
            }
            return response
        } catch let error as CalculationError {
            let field = request.method == "abstract_get_display_shift" ? "displayShift" : "lookback"
            return ["retCode": retCode(error), field: -1]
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
        if let function = params.funcName, function.hasPrefix("TA_") {
            let identifier = String(function.dropFirst(3))
            if let binding = streamRegistration[identifier] {
                return try verifyCatalogStream(identifier, request, binding)
            }
        }
        return ["error": "not_streamable"]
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

func retCode(_ error: CalculationError) -> Int {
    switch error {
    case .invalidStartIndex: 12
    case .invalidEndIndex: 13
    case .insufficientHistory: 17
    default: 2
    }
}
