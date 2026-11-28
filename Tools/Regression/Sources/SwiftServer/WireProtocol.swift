import Dispatch
import Foundation
import TALib

struct Request: Decodable {
    let method: String
    let params: Parameters
    let fields: WireFields

    private enum CodingKeys: String, CodingKey { case method, params }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        method = try container.decode(String.self, forKey: .method)
        params = try container.decode(Parameters.self, forKey: .params)
        fields = try container.decode(WireFields.self, forKey: .params)
    }
}

struct WireFields: Decodable {
    private struct Field: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { return nil }
    }

    private let fields: KeyedDecodingContainer<Field>

    init(from decoder: any Decoder) throws {
        fields = try decoder.container(keyedBy: Field.self)
    }

    func integer(_ name: String, default fallback: Int) throws -> Int {
        let value = try fields.decodeIfPresent(Int.self, forKey: Field(stringValue: name))
        return value == Int(Int32.min) ? fallback : value ?? fallback
    }

    func movingAverageType(_ name: String, default fallback: Int) throws -> MovingAverageType {
        let rawValue = try integer(name, default: fallback)
        guard let value = MovingAverageType(rawValue: rawValue) else {
            throw CalculationError.invalidParameter(name: name)
        }
        return value
    }

    func real(_ name: String, default fallback: Double) throws -> Double {
        let value = try fields.decodeIfPresent(Double.self, forKey: Field(stringValue: name))
        return value == -4e37 ? fallback : value ?? fallback
    }

    func series(_ series: SeriesMetadata, alias: String? = nil) throws -> NumericSeries {
        let canonical = Field(stringValue: series.name)
        let key = fields.contains(canonical) ? canonical : Field(stringValue: alias ?? series.name)
        switch series.kind {
        case .real: return .real(try fields.decode(HexSeries.self, forKey: key).values)
        case .integer: return .integer(try fields.decode([Int].self, forKey: key))
        }
    }

    func parameters(_ metadata: FunctionMetadata) throws -> [String: ParameterValue] {
        try Dictionary(uniqueKeysWithValues: metadata.parameters.map { parameter in
            let name = parameter.name
            switch parameter.defaultValue {
            case let .integer(fallback): return (name, .integer(try integer(name, default: fallback)))
            case let .real(fallback): return (name, .real(try real(name, default: fallback)))
            }
        })
    }
}

struct Parameters: Decodable {
    var key: String?
    var functions: [String]?
    var id: Int?
    var period: Int?
    var settingType: Int?
    var rangeType: Int?
    var avgPeriod: Int?
    var factorBits: String?
    var bench_mode: Int?
    var want_hash: Int?
    var funcName: String?
    var outputIdx: Int?
    var startIdx: Int?
    var endIdx: Int?
    var candleLegs: Int?
    var candleSettings: [CandleSettingField]?
    var candleScenario: [String]?
    var unstablePeriod: Int?
    var gen_shape: Int?
    var gen_seed: Int?
    var gen_n: Int?

    func corpusArguments() throws -> [String] {
        try [gen_shape, gen_seed, gen_n].map { String(try require($0)) }
    }
}


// The upstream driver ships IEEE-754 bits as concatenated 16-digit words.
// Use the same format for the reply, preserving the sign of zero and every bit.
struct HexSeries: Decodable {
    let values: [Double]

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        guard text.utf8.count.isMultiple(of: 16) else { throw ServerError.malformed }
        var words: [Double] = []
        var bits: UInt64 = 0
        for (index, byte) in text.utf8.enumerated() {
            let nibble: UInt8
            switch byte {
            case 48...57: nibble = byte - 48
            case 65...70: nibble = byte - 55
            case 97...102: nibble = byte - 87
            default: throw ServerError.malformed
            }
            bits = (bits << 4) | UInt64(nibble)
            if index % 16 == 15 { words.append(Double(bitPattern: bits)) }
        }
        values = words
    }

    static func encode(_ values: [Double]) -> String {
        values.map { value in
            let word = String(value.bitPattern, radix: 16)
            return String(repeating: "0", count: 16 - word.count) + word
        }.joined()
    }
}

func require<T>(_ value: T?) throws -> T {
    guard let value else { throw ServerError.malformed }
    return value
}

func runReference(_ arguments: [String]) throws -> [Substring] {
    let process = Process()
    let pipe = Pipe()
    process.executableURL = reference
    process.arguments = arguments
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = pipe
    defer {
        try? pipe.fileHandleForReading.close()
        try? pipe.fileHandleForWriting.close()
    }
    // waitUntilExit pumps the macOS run loop and can add a poll interval
    // to each short replay. Drain stdout before waiting for termination.
    let finished = DispatchSemaphore(value: 0)
    process.terminationHandler = { _ in finished.signal() }
    try process.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    finished.wait()
    guard process.terminationStatus == 0 else { throw ServerError.referenceFailed }
    return String(decoding: data, as: UTF8.self).split(separator: "\n")
}

func wireStabilization(_ value: Int) throws -> Stabilization {
    switch value {
    case 100_000_004: .automaticPrecision4
    case 100_000_008: .automaticPrecision8
    default: try Stabilization(bars: value)
    }
}

enum ServerError: Error {
    case unsupported
    case malformed
    case catalogMismatch(String)
    case referenceFailed
}
