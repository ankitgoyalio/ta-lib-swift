import Darwin
import TALib
import Testing

private enum SWAKCycleFilter: CaseIterable, Sendable {
    case highPass
    case twoPoleHighPass
    case bandPass

    var function: UnstableFunction {
        switch self {
        case .highPass: .swakHp
        case .twoPoleHighPass: .swak2php
        case .bandPass: .swakBp
        }
    }

    var periods: [Int] {
        switch self {
        case .highPass: [5, 20, 1000, 100_000]
        case .twoPoleHighPass: [2, 5, 20, 1000, 10_000]
        case .bandPass: [5, 20, 200, 2000]
        }
    }

    var bandwidths: [Double] { self == .bandPass ? [0.05, 0.1, 0.5] : [0.1] }

    func batch(
        _ input: [Double], period: Int, delta: Double = 0.1, range: ClosedRange<Int>? = nil,
        context: CalculationContext = .default
    ) throws -> BatchResult<[Double]> {
        switch self {
        case .highPass: try context.swak_hp(input, period: period, range: range)
        case .twoPoleHighPass: try context.swak_2php(input, period: period, range: range)
        case .bandPass: try context.swak_bp(input, period: period, delta: delta, range: range)
        }
    }

    func lookback(context: CalculationContext, period: Int) throws -> Int {
        switch self {
        case .highPass: try context.swak_hpLookback(period: period)
        case .twoPoleHighPass: try context.swak_2phpLookback(period: period)
        case .bandPass: try context.swak_bpLookback(period: period, delta: 0.05)
        }
    }

    // The decay bound used by the pinned C test_swak.c for response probes.
    func envelope(period: Int, delta: Double, after count: Int) -> Double {
        let frequency = 2 * Double.pi / Double(period)
        switch self {
        case .highPass:
            let cosine = cos(frequency)
            let radius = abs(1 - (cosine + sin(frequency) - 1) / cosine)
            return pow(radius, Double(count))
        case .twoPoleHighPass:
            let beta = 2.415 * (1 - cos(frequency))
            let radius = abs(1 - (-beta + sqrt(beta * beta + 2 * beta)))
            return Double(count) * pow(radius, Double(count))
        case .bandPass:
            let angle = 4 * Double.pi * delta / Double(period)
            let radius = sqrt((1 - sin(angle)) / cos(angle))
            return pow(radius, Double(count))
        }
    }
}

@Test(arguments: SWAKCycleFilter.allCases)
private func swakCycleFiltersMatchPinnedDCAndNyquistAssertions(_ filter: SWAKCycleFilter) throws {
    let alternating = (0..<20_000).map { $0.isMultiple(of: 2) ? 1.0 : -1.0 }
    let settled = alternating.count / 2
    for period in filter.periods {
        let count = min(60_000, max(4000, 30 * period))
        for delta in filter.bandwidths {
            for level in [0.00777, 100.0, 30000.7] {
                let result = try filter.batch(Array(repeating: level, count: count), period: period, delta: delta)
                #expect(result.outputOffset == 0)
                #expect(result.values.count == count)
                #expect(result.values.allSatisfy { $0.bitPattern == 0 })
            }

            let result = try filter.batch(alternating, period: period, delta: delta)
            #expect(result.outputOffset == 0)
            #expect(result.values.count == alternating.count)
            let transientScale = filter == .bandPass ? delta : 1
            guard Double(2 * period) <= Double(settled) * transientScale else { continue }
            let decay = 3 * filter.envelope(period: period, delta: delta, after: settled)
            #expect(decay <= 1e-3)
            let target = filter == .bandPass ? Array(repeating: 0.0, count: settled) : Array(alternating.suffix(settled))
            let error = zip(result.values.dropFirst(settled), target).map { abs($0 - $1) }.max()
            #expect(try #require(error) <= decay + 1e-12)
        }
    }
}

@Test private func bandPassPreservesTheCenterFrequencyAfterSettling() throws {
    let filter = SWAKCycleFilter.bandPass
    let count = 60_000
    let settled = count * 3 / 4
    for period in filter.periods {
        let input = (0..<count).map { cos(2 * Double.pi * Double($0) / Double(period)) }
        for delta in filter.bandwidths {
            let result = try filter.batch(input, period: period, delta: delta)
            #expect(result.outputOffset == 0)
            #expect(result.values.count == count)
            let error = zip(result.values.dropFirst(settled), input.dropFirst(settled))
                .map { abs($0 - $1) }.max()
            let bound = 3 * filter.envelope(period: period, delta: delta, after: settled) + 1e-10
            #expect(try #require(error) <= bound)
        }
    }
}

@Test(arguments: SWAKCycleFilter.allCases)
private func swakLookbackAndBoundsMatchPinnedAssertions(_ filter: SWAKCycleFilter) throws {
    let input = (0..<400).map { 100 + Double($0 % 17) - Double($0 % 5) }
    let minimum = try #require(filter.periods.first)
    let maximum = try #require(filter.periods.last)
    for extra in [0, 1, 3, 50] {
        let context = try CalculationContext(stabilization: [filter.function: Stabilization(bars: extra)])
        for period in filter.periods {
            #expect(try filter.lookback(context: context, period: period) == extra)
        }
        for start in [0, 60] {
            let result = try filter.batch(input, period: minimum, delta: 0.05, range: start...399, context: context)
            #expect(result.outputOffset == max(start, extra))
            #expect(result.values.count == 400 - max(start, extra))
        }
    }

    for period in [minimum - 1, maximum + 1] {
        #expect(throws: CalculationError.invalidParameter(name: "optInTimePeriod")) {
            try filter.batch(input, period: period)
        }
    }
    if filter == .bandPass {
        for delta in [0.049, 0.501] {
            #expect(throws: CalculationError.invalidParameter(name: "optInDelta")) {
                try filter.batch(input, period: 20, delta: delta)
            }
        }
    }
    for (period, delta) in [(minimum, 0.5), (maximum, 0.05)] {
        let result = try filter.batch(input, period: period, delta: delta)
        #expect(result.outputOffset == 0)
        #expect(result.values.count == input.count)
        #expect(result.values.allSatisfy { abs($0) < 1000 })
    }
}

private func swakReferenceSeries(count: Int) -> [Double] {
    (0..<count).map { index in
        let bar = Double(index)
        return 100 + 10 * sin(bar / 7) + 0.15 * bar + 2 * sin(bar / 2.3)
    }
}

@Test private func swakCycleFiltersMatchPinnedGoldenAndConditioningValues() throws {
    // Frozen high-precision values from test_swak.c.
    let bars = [0, 1, 2, 10, 19, 100, 500, 1000, 1199]
    let cases: [(SWAKCycleFilter, [Double])] = [
        (.highPass, [
            0, 2.08578750310559435, 3.44083779157216885, 0.899393518790790769,
            -1.41232732329778310, 1.78589982044724604, -2.35441575501536171,
            0.0206178853125851512, 2.57183745360370208,
        ]),
        (.twoPoleHighPass, [
            0, 1.58098936244228661, 1.83201534137916155, -0.744889218080521887,
            -1.13593692970976368, 0.0848822166360145292, -1.55074996769183682,
            0.897460181170890103, 0.195163082787267517,
        ]),
        (.bandPass, [
            0, 0.0736168740559686036, 0.277334960845761869, 0.925884431552123965,
            -0.804144579561751893, -0.531168357062935304, -0.225745496512508775,
            -0.152703253764034375, -0.423559364649652048,
        ]),
    ]
    let input = swakReferenceSeries(count: 1200)
    for (filter, expected) in cases {
        let result = try filter.batch(input, period: 20)
        #expect(result.outputOffset == 0)
        try #require(result.values.count == input.count)
        for (bar, value) in zip(bars, expected) {
            #expect(abs(result.values[bar] - value) <= 1e-12)
        }
    }

    let longInput = swakReferenceSeries(count: 20_000)
    let conditioned = try SWAKCycleFilter.bandPass.batch(longInput, period: 2000, delta: 0.05)
    #expect(conditioned.outputOffset == 0)
    try #require(conditioned.values.count == longInput.count)
    let samples = [(1000, 8.83578336954305676), (5000, 6.94599135761044018),
                   (10_000, 3.80275530291380548), (19_999, 4.57574609786069786)]
    for (bar, value) in samples {
        #expect(abs(conditioned.values[bar] - value) <= 1e-9)
    }
}

@Test private func swakCycleFiltersMatchPinnedExternalOracles() throws {
    // LEAN and eSignal reference outputs from the settled bars in test_swak.c.
    let cases: [(SWAKCycleFilter, Int, Double, Double, Double)] = [
        (.highPass, 5, 0.1, 0.932993668517707153, -0.00529813452315126398),
        (.highPass, 40, 0.1, 6.14218338347589210, 6.16192965396030079),
        (.twoPoleHighPass, 5, 0.1, 0.134669354356382387, -0.180836061609586624),
        (.twoPoleHighPass, 40, 0.1, 0.615801805003232450, -1.67615004713303128),
        (.highPass, 10, 0.1, 1.83979255443937362, 0.457706339989101429),
        (.twoPoleHighPass, 10, 0.1, 0.242726180103395694, -0.492711094032510732),
        (.bandPass, 20, 0.1, 0.760910708736650454, 1.17927731098047217),
        (.bandPass, 20, 0.3, 2.25254371809556897, 3.33190903522994741),
        (.bandPass, 10, 0.1, 0.470839018433414953, -0.255166994385333246),
        (.bandPass, 5, 0.5, 1.30839332619827142, 0.0777053521872017872),
    ]
    let input = swakReferenceSeries(count: 3000)
    for (filter, period, delta, middle, last) in cases {
        let result = try filter.batch(input, period: period, delta: delta)
        #expect(result.outputOffset == 0)
        try #require(result.values.count == input.count)
        #expect(abs(result.values[1500] - middle) <= 1e-12)
        #expect(abs(result.values[2999] - last) <= 1e-12)
    }
}
