import TALib
import Testing

@Test func dynamicQueriesUseNamedParametersAndOutputs() throws {
    let context = CalculationContext.default
    #expect(try context.lookback("SMA") == context.smaLookback())

    let dpo: [String: ParameterValue] = ["optInTimePeriod": .integer(10)]
    #expect(try context.lookback("DPO", parameters: dpo) == 9)
    #expect(try context.displayShift("DPO", output: "outReal", parameters: dpo) == -6)

    let ichimoku: [String: ParameterValue] = [
        "optInTenkanPeriod": .integer(3), "optInKijunPeriod": .integer(5),
        "optInSenkouBPeriod": .integer(7),
    ]
    #expect(try context.lookback("ICHIMOKU", parameters: ichimoku) == 6)
    let names = ["outTenkanSen", "outKijunSen", "outSenkouSpanA", "outSenkouSpanB"]
    let shifts = try names.map { try context.displayShift("ICHIMOKU", output: $0, parameters: ichimoku) }
    #expect(shifts == [0, 0, 5, 5])
    #expect(try context.displayShift("MACD", output: "outMACDSignal") == 0)
}

@Test func dynamicQueriesUseTheReceivingContextsSettings() throws {
    let setting = try CandleSetting(range: .highLow, averagePeriod: 4, factor: 0.2)
    let custom = try CalculationContext(
        emaStabilization: Stabilization(bars: 8), candleSettings: CandleSettings(bodyDoji: setting)
    )
    let defaults = CalculationContext.default
    let options: [String: ParameterValue] = ["optInTimePeriod": .integer(3)]
    #expect(try defaults.lookback("EMA", parameters: options) == 2)
    #expect(try custom.lookback("EMA", parameters: options) == 10)
    #expect(try defaults.lookback("CDLDOJI") == 10)
    #expect(try custom.lookback("CDLDOJI") == 4)
}

@Test func dynamicQueriesValidateIdentifiersOutputsAndParameterValues() throws {
    let context = CalculationContext.default
    #expect(throws: CalculationError.unknownFunction("sma")) {
        try context.lookback("sma")
    }
    #expect(throws: CalculationError.invalidOutput(name: "outMissing")) {
        try context.displayShift("ICHIMOKU", output: "outMissing")
    }
    #expect(throws: CalculationError.invalidParameter(name: "period")) {
        try context.lookback("SMA", parameters: ["period": .integer(3)])
    }
    #expect(throws: CalculationError.invalidParameter(name: "optInTimePeriod")) {
        try context.lookback("SMA", parameters: ["optInTimePeriod": .real(3)])
    }
    #expect(throws: CalculationError.invalidParameter(name: "optInTimePeriod")) {
        try context.displayShift("DPO", output: "outReal", parameters: ["optInTimePeriod": .integer(1)])
    }
    #expect(throws: CalculationError.invalidParameter(name: "optInMAType")) {
        try context.lookback("MA", parameters: ["optInMAType": .integer(999)])
    }
    #expect(throws: CalculationError.invalidParameter(name: "optInTimePeriod")) {
        try context.lookback("FRAMA", parameters: ["optInTimePeriod": .integer(3)])
    }
}

@Test func movingAverageDefaultSelectionUsesEachFunctionsPinnedDefault() throws {
    let context = CalculationContext.default
    let high = [6.0, 8, 9, 10, 10, 11, 10, 11, 9]
    let low = [1.0, 2, 2, 3, 5, 4, 4, 3, 3]
    let close = [4.0, 5, 3, 6, 9, 6, 5, 8, 5]

    let expected = try context.kdj(
        high: high, low: low, close: close, fastKPeriod: 3,
        slowKPeriod: 2, slowKMAType: .rma, slowDPeriod: 2, slowDMAType: .rma
    )
    let sentinel = try context.kdj(
        high: high, low: low, close: close, fastKPeriod: 3,
        slowKPeriod: 2, slowKMAType: .default, slowDPeriod: 2, slowDMAType: .default
    )
    let fill = try context.openKDJAndFill(
        high: high, low: low, close: close, fastKPeriod: 3,
        slowKPeriod: 2, slowKMAType: .default, slowDPeriod: 2, slowDMAType: .default
    )
    let lookback = try context.lookback("KDJ", parameters: [
        "optInFastK_Period": .integer(3), "optInSlowK_Period": .integer(2),
        "optInSlowK_MAType": .integer(MovingAverageType.default.rawValue),
        "optInSlowD_Period": .integer(2), "optInSlowD_MAType": .integer(MovingAverageType.default.rawValue),
    ])
    #expect(lookback == expected.outputOffset)
    #expect(sentinel == expected)
    #expect(fill.result == expected)
}
