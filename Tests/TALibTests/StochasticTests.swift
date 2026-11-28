import TALib
import Testing

@Test func stochasticAlignsConfiguredSmoothingWithTheFastWindow() throws {
    let context = CalculationContext()
    let high = [10.0, 10, 10, 10]
    let low = [0.0, 0, 0, 0]
    let close = [2.0, 4, 8, 10]
    let result = try context.stochf(
        high: high, low: low, close: close, fastK_Period: 2, fastD_Period: 2, fastD_MAType: .ema
    )
    #expect(result.outputOffset == 2)
    #expect(result.values.fastK == [80, 100])
    #expect(result.values.fastD == [60, 60.0.addingProduct(40, 2.0 / 3)])
    let stream = try context.openSTOCHF(
        high: Array(high.prefix(3)), low: Array(low.prefix(3)), close: Array(close.prefix(3)),
        fastK_Period: 2, fastD_Period: 2, fastD_MAType: .ema
    )
    #expect(try stream.peek(high: 10, low: 0, close: 10).fastD == result.values.fastD.last)
}

@Test func stochasticRSIMatchesPinnedMachineFlatWindows() throws {
    // Upstream test_stoch.c, issue #107 end-to-end STOCHRSI fixture.
    let prices: [Double] = [
        6, 7, 7, 6, 4, 3, 5, 7, 5, 7, 5, 3, 4, 4, 3, 3, 3, 4, 6, 5,
        6, 7, 7, 3, 3, 3, 5, 4, 6, 3, 4, 6, 4, 6, 3, 4, 5, 7, 4, 4,
    ]
    let expected: [Double] = [
        100, 100, 0, 100, 100, 0, 0, 0, 0, 100, 0, 100, 0, 100, 100, 0, 100, 0, 100, 100, 100, 0, 0,
    ]
    let context = CalculationContext()
    let batch = try context.stochrsi(prices, fastK_Period: 2)
    let filled = try context.openSTOCHRSIAndFill(history: prices, fastK_Period: 2)
    #expect(batch.outputOffset == 17)
    #expect(batch.values.fastK == expected)
    #expect(filled.result.values == batch.values)
}
