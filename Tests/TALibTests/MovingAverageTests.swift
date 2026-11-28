import TALib
import Testing

@Test func movingAverageIdentityPreservesTheRequestedRangeAndSignedZero() throws {
    let context = CalculationContext()
    let input = [5.0, -0.0, 3.0, 2.0]
    let disabled = try context.ma(input, period: 30, maType: .disabled, range: 1...2)
    #expect(disabled.outputOffset == 1)
    #expect(disabled.values.map(\.bitPattern) == [-0.0, 3.0].map(\.bitPattern))
    #expect(try context.maLookback(period: 1, maType: .mama) == 0)
    let filled = try context.openMAAndFill(history: input, period: 1, maType: .mama)
    #expect(filled.result.values.map(\.bitPattern) == input.map(\.bitPattern))
    #expect(try filled.stream.peek(-0.0).bitPattern == (-0.0).bitPattern)
}

@Test func movingAverageDispatchUsesChildAlignmentAndPinnedEnumValues() throws {
    let configuration = CalculationContext(stabilization: [.ema: try Stabilization(bars: 2)])
    let prices = (1...40).map(Double.init)
    let typed = try configuration.ma(prices, period: 3, maType: .dema, range: 10...12)
    #expect(typed.outputOffset == 10)
    #expect(try configuration.maLookback(period: 3, maType: .dema) == 8)
    #expect(typed.values == [11, 12, 13])

    let dynamic = try configuration.calculate(
        "MA", inputs: ["inReal": .real(prices)],
        parameters: ["optInTimePeriod": .integer(3), "optInMAType": .integer(3)], range: 10...12
    )
    #expect(dynamic.outputOffset == 10)
    #expect(dynamic.values["outReal"] == .real([11, 12, 13]))
    #expect(throws: CalculationError.invalidParameter(name: "optInMAType")) {
        try configuration.calculate(
            "MA", inputs: ["inReal": .real(prices)], parameters: ["optInMAType": .integer(16)]
        )
    }

    let options = configuration.metadata(for: "MA")?.parameters
    guard case let .integerList(choices) = options?.last?.bounds else {
        Issue.record("MA needs a discrete list of moving-average choices")
        return
    }
    #expect(choices.map(\.value) == MovingAverageType.allCases.map(\.rawValue))
    #expect(try configuration.ma(prices, period: 2, maType: .default).values.first == 1.5)
}
