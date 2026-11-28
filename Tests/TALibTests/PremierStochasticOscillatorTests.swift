import TALib
import Testing

@Test func premierStochasticOscillatorKeepsThePeriodOneRecurrence() throws {
    let context = CalculationContext()
    let high = [Double.leastNonzeroMagnitude, 1]
    let low = [0.0, 0]
    let close = [1.0, 0.5]
    let batch = try context.pso(high: high, low: low, close: close, fastKPeriod: 1, emaPeriod: 1)
    #expect(batch.outputOffset == 0)
    #expect(batch.values.first == 1)
    #expect(batch.values.last?.isNaN == true)
    let stream = try context.openPSO(high: [high[0]], low: [low[0]], close: [close[0]], fastKPeriod: 1, emaPeriod: 1)
    #expect(try stream.peek(high: high[1], low: low[1], close: close[1]).isNaN)
}
