import TALib
import Testing

@Test func rateOfChangeVariantsMatchPinnedPeriodOneAndZeroDenominator() throws {
    let context = CalculationContext.default
    let input: [Double] = [0, 8, 6]
    let cases: [(String, [Double])] = [
        ("ROC", [0, -25]), ("ROCP", [0, -0.25]), ("ROCR", [0, 0.75]), ("ROCR100", [0, 75]),
    ]
    for (name, expected) in cases {
        let result = try context.calculate(
            name, inputs: ["inReal": .real(input)], parameters: ["optInTimePeriod": .integer(1)]
        )
        #expect(result.outputOffset == 1)
        #expect(result.values["outReal"] == .real(expected))
    }
    var stream = try context.openROCR(history: Array(input.prefix(2)), period: 1)
    var copy = stream
    #expect(try stream.peek(6) == 0.75)
    #expect(try copy.update(2) == 0.25)
    #expect(try stream.update(6) == 0.75)
}
