import TALib
import Testing

private let cycleHistory = (0..<120).map { index -> Double in
    let polynomial = index * index * 17 + index * 9
    return Double(polynomial % 91 - 30)
}

@Test func dominantCyclePeriodSeedsFromTheRequestedRange() throws {
    let context = CalculationContext.default
    let result = try context.ht_dcperiod(cycleHistory, range: 41...43)

    // TA_HT_DCPERIOD from the pinned C reference, with startIdx 41.
    let reference = [11.270285071445134, 11.447805819721703, 11.65810274651245]
    #expect(result.outputOffset == 41)
    #expect(result.values.count == reference.count)
    for (value, expected) in zip(result.values, reference) {
        #expect(abs(value - expected) <= 1e-9 * max(1, abs(expected)))
    }
}

@Test func phasorAlignsItsNamedOutputsAndStreamWarmUp() throws {
    let context = CalculationContext.default
    let result = try context.ht_phasor(cycleHistory, range: 41...43)
    #expect(result.outputOffset == 41)
    expectCycleValues(result.values.inPhase, [0.4665707825289131, 0.78879728033281493, -0.12183807951402963])
    expectCycleValues(result.values.quadrature, [7.2879057897172261, -0.7218358612427489, -8.6618624940048949])

    let fixed = try CalculationContext(stabilization: [.htPhasor: Stabilization(bars: 5)])
    let lookback = fixed.ht_phasorLookback()
    #expect(lookback == 37)
    #expect(context.ht_phasorLookback() == 32)
    #expect(throws: CalculationError.self) {
        try fixed.openHT_PHASOR(history: Array(cycleHistory.prefix(lookback)))
    }
    let filled = try fixed.openHT_PHASORAndFill(history: Array(cycleHistory.prefix(lookback + 3)))
    let batch = try fixed.ht_phasor(cycleHistory)
    #expect(filled.result.outputOffset == lookback)
    #expect(filled.result.values.inPhase == Array(batch.values.inPhase.prefix(3)))
    #expect(filled.result.values.quadrature == Array(batch.values.quadrature.prefix(3)))

    var stream = filled.stream
    let copy = stream
    let next = cycleHistory[lookback + 3]
    let peek = try stream.peek(next)
    #expect(try stream.update(next) == peek)
    #expect(copy.outputRange == lookback...(lookback + 2))
    #expect(stream.outputRange == lookback...(lookback + 3))
}

@Test func onePoleHighPassUsesItsOwnAutomaticStabilization() throws {
    let context = CalculationContext(stabilization: [.swakHp: .automaticPrecision4])
    #expect(try context.swak_hpLookback(period: 13) == 22)
    #expect(try CalculationContext.default.swak_hpLookback(period: 13) == 0)
    let result = try context.swak_hp(cycleHistory, period: 13, range: 41...43)
    #expect(result.outputOffset == 41)
    expectCycleValues(result.values, [-31.365361796548438, 25.163307333830272, 13.607228510351634])
}

private func expectCycleValues(_ actual: [Double], _ reference: [Double]) {
    #expect(actual.count == reference.count)
    for (value, expected) in zip(actual, reference) {
        #expect(abs(value - expected) <= 1e-9 * max(1, abs(expected)))
    }
}

@Test func twoPoleHighPassReseedsAndConsumesFixedStabilization() throws {
    let context = try CalculationContext(stabilization: [.swak2php: Stabilization(bars: 6)])
    #expect(try context.swak_2phpLookback(period: 13) == 6)
    let result = try context.swak_2php(cycleHistory, period: 13, range: 41...43)
    #expect(result.outputOffset == 41)
    expectCycleValues(result.values, [-34.156706161916219, 25.852145010283483, 1.6035727291918518])
}
