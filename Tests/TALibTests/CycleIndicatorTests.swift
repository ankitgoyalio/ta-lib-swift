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
    expectCycleValues(result.values, reference)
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

@Test func hilbertCyclesMatchPinnedDailyHistoryAssertions() throws {
    let context = CalculationContext.default
    let mid = try context.medprice(high: upstreamDailyHigh, low: upstreamDailyLow).values
    // Expected offsets, counts, and rounded samples from test_1in_1out.c
    // and test_1in_2out.c in the pinned C suite.
    let period = try context.ht_dcperiod(mid, range: 0...251)
    #expect(period.outputOffset == 32)
    #expect(period.values.count == 220)
    expectUpstreamSamples(period.values, [(0, 15.5527), (219, 18.6140)])

    let phase = try context.ht_dcphase(mid, range: 0...251)
    #expect(phase.outputOffset == 63)
    #expect(phase.values.count == 189)
    expectUpstreamSamples(phase.values, [(0, 22.1495), (186, -31.182), (187, 23.2691), (188, 47.2765)])

    let trend = try context.ht_trendmode(mid, range: 0...251)
    #expect(trend.outputOffset == 63)
    #expect(trend.values.count == 189)
    #expect(trend.values.first == 1)

    let phasor = try context.ht_phasor(mid, range: 0...251)
    #expect(phasor.outputOffset == 32)
    #expect(phasor.values.inPhase.count == 220)
    #expect(phasor.values.quadrature.count == 220)
    expectUpstreamSamples(phasor.values.inPhase, [(0, 0.9456), (1, 2.7539), (9, -0.7235), (218, 0.8386), (219, 0.3258)])
    expectUpstreamSamples(phasor.values.quadrature, [(0, 5.2143), (1, 2.4129), (9, -5.9336), (218, -0.8913), (219, -0.9447)])

    let sine = try context.ht_sine(mid, range: 0...251)
    #expect(sine.outputOffset == 63)
    #expect(sine.values.sine.count == 189)
    #expect(sine.values.leadSine.count == 189)
    expectUpstreamSamples(sine.values.sine, [(0, 0.38), (1, 0.77), (5, 0.65), (185, -0.94), (186, -0.52), (188, 0.73)])
    expectUpstreamSamples(sine.values.leadSine, [(0, 0.92), (1, 1.00), (5, -0.08), (185, -0.44), (186, 0.24), (188, 1.00)])
}

@Test func sineAndTrendModePreserveTheirNamedAndIntegerOutputAlignment() throws {
    let context = CalculationContext.default
    let sine = try context.ht_sine(cycleHistory, range: 71...73)
    #expect(sine.outputOffset == 71)
    expectCycleValues(sine.values.sine, [-0.99309312934981486, -0.74564269635114999, 0.89000878224954216])
    expectCycleValues(sine.values.leadSine, [-0.61925892876348554, -0.056071243567704168, 0.95173190243857453])

    let dynamic = try context.calculate("HT_SINE", inputs: ["inReal": .real(cycleHistory)], range: 71...73)
    #expect(dynamic.outputOffset == sine.outputOffset)
    #expect(dynamic.values == ["outSine": .real(sine.values.sine), "outLeadSine": .real(sine.values.leadSine)])

    let trend = try context.openHT_TRENDMODEAndFill(history: cycleHistory)
    #expect(trend.result.outputOffset == 63)
    #expect(trend.result.values == Array(repeating: 1, count: 56) + [0])
    #expect(trend.stream.value == 0)
}

private func expectUpstreamSamples(_ values: [Double], _ samples: [(Int, Double)]) {
    for (index, expected) in samples {
        guard values.indices.contains(index) else {
            Issue.record("Missing output at index \(index)")
            continue
        }
        #expect(abs(values[index] - expected) <= 0.01)
    }
}

@Test func bandPassPrecisionEightUsesDeltaForItsWarmUp() throws {
    let context = CalculationContext(stabilization: [.swakBp: .automaticPrecision8])
    #expect(try context.swak_bpLookback(period: 5, delta: 0.5) == 34)
    #expect(try context.swak_bpLookback(period: 2000, delta: 0.05) == 133_334)
    let result = try context.swak_bp(cycleHistory, period: 5, delta: 0.5, range: 41...43)
    #expect(result.outputOffset == 41)
    expectCycleValues(result.values, [8.8049503054646561, -4.2777775598430079, 19.376969904742992])
}
