import Foundation

struct Request: Decodable {
    let method: String
    let params: Parameters
}

struct Parameters: Decodable {
    var key: String?
    var funcName: String?
    var startIdx: Int?
    var endIdx: Int?
    var inReal: HexSeries?
    var inOpen: HexSeries?
    var inHigh: HexSeries?
    var inLow: HexSeries?
    var inClose: HexSeries?
    var candleLegs: Int?
    var optInTimePeriod: Int?
    var optInFastPeriod: Int?
    var optInSlowPeriod: Int?
    var optInSignalPeriod: Int?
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
    process.standardOutput = pipe
    try process.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { throw ServerError.referenceFailed }
    return String(decoding: data, as: UTF8.self).split(separator: "\n")
}

enum ServerError: Error {
    case unsupported
    case malformed
    case referenceFailed
    case emaMismatch(String)
    case macdMismatch(String)
}
