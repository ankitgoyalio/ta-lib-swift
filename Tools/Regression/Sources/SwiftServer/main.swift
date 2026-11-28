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
    case "TA_CDLDOJI":
        return try batchCDLDOJI(params)
    case "abstract_get_lookback":
        if params.funcName == "CDLDOJI" {
            return ["retCode": 0, "lookback": context.cdldojiLookback()]
        }
        guard params.funcName == "SMA" else { throw ServerError.unsupported }
        let period = try smaPeriod(params)
        do { return ["retCode": 0, "lookback": try context.smaLookback(period: period)] }
        catch let error as CalculationError { return ["retCode": retCode(error), "lookback": -1] }
    case "fuzz_in_hash":
        return ["in_hash": try runReference(["hash"] + params.corpusArguments()).first ?? ""]
    case "stream_verify":
        if params.funcName == "TA_CDLDOJI" { return try verifyCDLDOJI(params) }
        guard params.funcName == "TA_SMA" else { return ["error": "not_streamable"] }
        return try verifySMA(params)
    default:
        throw ServerError.unsupported
    }
}

func smaPeriod(_ params: Parameters) throws -> Int {
    if let period = params.optInTimePeriod, period != Int(Int32.min) { return period }
    let metadata = try require(context.metadata(for: "SMA"))
    guard let value = metadata.parameters.first?.defaultValue, case let .integer(period) = value else {
        throw ServerError.malformed
    }
    return period
}

func batch(_ params: Parameters) throws -> [String: Any] {
    let start = try require(params.startIdx)
    let end = try require(params.endIdx)
    let input = try require(params.inReal).values
    let period = try smaPeriod(params)
    do {
        // C's wire format can represent a reversed interval, which cannot be
        // represented as a Swift ClosedRange.
        if end < start {
            if start < 0 { throw CalculationError.invalidStartIndex(start) }
            throw CalculationError.invalidEndIndex(end)
        }
        let clock = ContinuousClock()
        let began = clock.now
        let result = try context.calculate(
            "SMA", inputs: ["inReal": .real(input)],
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
