import TALib
import Testing

private struct PriceFixture: Sendable {
    let name: String
    let stabilization: UnstableFunction?
    let period: Int?
    let extra: Int
    let range: ClosedRange<Int>
    let offset: Int
    let count: Int
    let samples: [(index: Int, value: Double)]

    init(
        _ name: String, _ stabilization: UnstableFunction?, period: Int? = nil,
        extra: Int = 0, range: ClosedRange<Int> = 0...251,
        offset: Int, count: Int, samples: [(Int, Double)]
    ) {
        self.name = name
        self.stabilization = stabilization
        self.period = period
        self.extra = extra
        self.range = range
        self.offset = offset
        self.count = count
        self.samples = samples
    }
}

// Shared expected-value rows from the pinned test_adx.c and test_trange.c.
// Their decimal expectations use the C suite's absolute 0.01 tolerance.
private let priceFixtures: [PriceFixture] = [
    PriceFixture("MINUS_DI", .minusDi, period: 1, offset: 1, count: 251,
                 samples: [(0, 0.0)]),
    PriceFixture("PLUS_DI", .plusDi, period: 1, offset: 1, count: 251,
                 samples: [(0, 0.478)]),
    PriceFixture("MINUS_DM", .minusDm, period: 1, offset: 1, count: 251,
                 samples: [(0, 0.0)]),
    PriceFixture("PLUS_DM", .plusDm, period: 1, offset: 1, count: 251,
                 samples: [(0, 1.69)]),
    PriceFixture("MINUS_DI", .minusDi, period: 1, extra: 9, offset: 1, count: 251,
                 samples: [(0, 0.0)]),
    PriceFixture("PLUS_DI", .plusDi, period: 1, extra: 9, offset: 1, count: 251,
                 samples: [(0, 0.478)]),
    PriceFixture("MINUS_DM", .minusDm, period: 1, extra: 9, offset: 1, count: 251,
                 samples: [(0, 0.0)]),
    PriceFixture("PLUS_DM", .plusDm, period: 1, extra: 9, offset: 1, count: 251,
                 samples: [(0, 1.69)]),
    PriceFixture("ADXR", .adx, period: 14, offset: 40, count: 212,
                 samples: [(0, 19.8666), (1, 18.9092), (210, 21.5972), (211, 20.4920)]),
    PriceFixture("PLUS_DM", .plusDm, period: 14, offset: 13, count: 239,
                 samples: [(0, 10.28), (237, 10.3240038), (238, 9.58)]),
    PriceFixture("PLUS_DI", .plusDi, period: 14, offset: 14, count: 238,
                 samples: [(0, 20.3781), (13, 22.1073), (14, 20.3746), (237, 21.0000)]),
    PriceFixture("MINUS_DM", .minusDm, period: 14, offset: 13, count: 239,
                 samples: [(0, 12.995), (237, 8.33), (238, 9.67754537)]),
    PriceFixture("MINUS_DI", .minusDi, period: 14, offset: 14, count: 238,
                 samples: [(0, 30.1684), (14, 24.969182), (237, 21.1988)]),
    PriceFixture("DX", .dx, period: 14, offset: 14, count: 238,
                 samples: [(0, 19.3689), (1, 9.7131), (2, 17.2905), (236, 10.6731), (237, 0.4722)]),
    PriceFixture("ADX", .adx, period: 14, offset: 27, count: 225,
                 samples: [(0, 23.0000), (1, 22.0802), (223, 16.6840), (224, 15.5260)]),
    PriceFixture("TRANGE", nil, offset: 1, count: 251,
                 samples: [(0, 3.535), (12, 9.685), (40, 5.125), (250, 2.88)]),
    PriceFixture("ATR", .atr, period: 1, offset: 1, count: 251,
                 samples: [(0, 3.535), (12, 9.685), (40, 5.125), (250, 2.88)]),
    PriceFixture("ATR", .atr, period: 14, extra: 1, range: 14...15, offset: 15, count: 1,
                 samples: [(0, 3.4876)]),
    PriceFixture("ATR", .atr, period: 14, extra: 1, range: 15...16, offset: 15, count: 2,
                 samples: [(0, 3.4876)]),
    PriceFixture("ATR", .atr, period: 14, offset: 14, count: 238,
                 samples: [(0, 3.578), (1, 3.4876), (2, 3.55), (12, 3.245), (13, 3.394), (14, 3.413), (237, 3.26)]),
]

@Test(arguments: priceFixtures)
private func reproducesUpstreamPriceFixtures(_ fixture: PriceFixture) throws {
    var settings: [UnstableFunction: Stabilization] = [:]
    if let id = fixture.stabilization {
        settings[id] = try Stabilization(bars: fixture.extra)
    }
    let context = CalculationContext(stabilization: settings)
    var inputs: [String: NumericSeries] = [
        "inHigh": .real(upstreamDailyHigh), "inLow": .real(upstreamDailyLow),
    ]
    if fixture.name != "PLUS_DM" && fixture.name != "MINUS_DM" {
        inputs["inClose"] = .real(upstreamDailyClose)
    }
    let parameters: [String: ParameterValue] = fixture.period.map { ["optInTimePeriod": .integer($0)] } ?? [:]
    let result = try context.calculate(fixture.name, inputs: inputs, parameters: parameters, range: fixture.range)
    let series = try #require(result.values["outReal"])
    guard case let .real(values) = series else {
        Issue.record("Expected real outputs for \(fixture.name)")
        return
    }
    #expect(result.outputOffset == fixture.offset)
    try #require(values.count == fixture.count)
    let finite = values.allSatisfy(\.isFinite)
    #expect(finite)
    for (index, expected) in fixture.samples {
        #expect(abs(values[index] - expected) <= 0.01)
    }
}
