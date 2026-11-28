import TALib
import Testing

@Test func adxrUsesADXStabilizationAndDelayedADX() throws {
    let context = CalculationContext(stabilization: [.adx: try Stabilization(bars: 1)])
    let high: [Double] = [2, 3, 4, 5, 6, 7, 8]
    let low: [Double] = [0, 1, 2, 3, 4, 5, 6]
    let close: [Double] = [1, 2, 3, 4, 5, 6, 7]

    #expect(try context.adxLookback(period: 2) == 4)
    #expect(try context.adxrLookback(period: 2) == 5)
    let batch = try context.adxr(high: high, low: low, close: close, period: 2, range: 6...6)
    #expect(batch.outputOffset == 6)
    #expect(batch.values == [100])

    let filled = try context.openADXRAndFill(high: high, low: low, close: close, period: 2)
    #expect(filled.result.outputOffset == 5)
    #expect(filled.result.values == [100, 100])
}

@Test func directionalModesUseRawRatiosAndWilderSmoothing() throws {
    let context = CalculationContext(stabilization: [
        .plusDi: try Stabilization(bars: 1), .plusDm: try Stabilization(bars: 1),
    ])
    let high: [Double] = [2, 3, 4, 5]
    let low: [Double] = [0, 1, 2, 3]
    let close: [Double] = [1, 2, 3, 4]
    #expect(try context.plus_diLookback(period: 1) == 1)
    #expect(try context.plus_dmLookback(period: 1) == 1)
    #expect(try context.plus_diLookback(period: 2) == 3)
    #expect(try context.plus_dmLookback(period: 2) == 2)
    #expect(try context.plus_di(high: high, low: low, close: close, period: 1).values == [0.5, 0.5, 0.5])
    #expect(try context.plus_dm(high: high, low: low, period: 1).values == [1, 1, 1])

    var stream = try context.openPLUS_DI(high: high, low: low, close: close, period: 2)
    #expect(stream.outputRange == 3...3)
    #expect(stream.value == 50)
    #expect(try stream.peek(high: 6, low: 4, close: 5) == 50)
    #expect(throws: CalculationError.nonFiniteInput(series: "inLow", index: 4)) {
        try stream.update(high: 6, low: .infinity, close: 5)
    }
    #expect(try stream.update(high: 6, low: 4, close: 5) == 50)
}

@Test func flatDirectionalIndexUsesZeroAtTheFirstOutput() throws {
    let flat = Array(repeating: 10.0, count: 8)
    let context = CalculationContext(stabilization: [.dx: try Stabilization(bars: 2)])
    let result = try context.dx(high: flat, low: flat, close: flat, period: 2, range: 5...7)
    #expect(result.outputOffset == 5)
    #expect(result.values == [0, 0, 0])
    #expect(throws: CalculationError.misalignedInput(series: "inLow", expectedCount: 8, actualCount: 7)) {
        try context.dx(high: flat, low: Array(flat.dropLast()), close: flat, period: 2)
    }
}
