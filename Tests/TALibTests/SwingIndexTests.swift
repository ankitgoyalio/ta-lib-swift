import TALib
import Testing

@Test func swingIndexKeepsThePinnedZeroRadiusWithOverflowingGaps() throws {
    let context = CalculationContext()
    let flat = [1e308, -1e308]
    let batch = try context.si(open: flat, high: flat, low: flat, close: flat)
    #expect(batch.outputOffset == 1)
    #expect(batch.values == [0])
    let stream = try context.openSI(open: flat, high: flat, low: flat, close: flat)
    #expect(try stream.peek(open: 1e308, high: 1e308, low: 1e308, close: 1e308) == 0)
}
