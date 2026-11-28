import TALib
import Testing

@Test func stabilizationSettingsUseIndependentFunctionIDs() throws {
    let atr = try Stabilization(bars: 7)
    let ema = try Stabilization(bars: 3)
    let context = CalculationContext(stabilization: [.atr: atr, .ema: ema])

    #expect(context.stabilization(for: .atr) == atr)
    #expect(context.stabilization(for: .adx) == .none)
    #expect(context.emaStabilization == ema)
    #expect(try context.emaLookback(period: 2) == 4)
    #expect(try CalculationContext.default.emaLookback(period: 2) == 1)
}
