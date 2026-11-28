import TALib
import XCTest

final class CandleSettingsTests: XCTestCase {
    // TA_CANDLE_DEFAULT_SETTINGS in the pinned src/ta_common/ta_global.c.
    func testPinnedDefaults() throws {
        let settings = CandleSettings()
        for (actual, range, period, factor): (CandleSetting, CandleRange, Int, Double) in [
            (settings.bodyLong, .realBody, 10, 1),
            (settings.bodyVeryLong, .realBody, 10, 3),
            (settings.bodyShort, .realBody, 10, 1),
            (settings.bodyDoji, .highLow, 10, 0.1),
            (settings.shadowLong, .realBody, 0, 1),
            (settings.shadowVeryLong, .realBody, 0, 2),
            (settings.shadowShort, .shadows, 10, 1),
            (settings.shadowVeryShort, .highLow, 10, 0.1),
            (settings.near, .highLow, 5, 0.2),
            (settings.far, .highLow, 5, 0.6),
            (settings.equal, .highLow, 5, 0.05),
        ] {
            XCTAssertEqual(actual, try CandleSetting(range: range, averagePeriod: period, factor: factor))
        }
    }

    func testCustomThresholdsPreserveTheDojiInitializerAndDefault() throws {
        let makeDojiSettings: (CandleSetting) -> CandleSettings = CandleSettings.init(bodyDoji:)
        let doji = try CandleSetting(range: .shadows, averagePeriod: 2, factor: 0.25)
        let near = try CandleSetting(range: .realBody, averagePeriod: 3, factor: 2)
        XCTAssertEqual(makeDojiSettings(doji).near, CandleSettings().near)
        let settings = CandleSettings(bodyDoji: doji, near: near)
        XCTAssertEqual(settings.near, near)
        XCTAssertEqual(CalculationContext(candleSettings: settings).cdldojiLookback(), 2)
        XCTAssertEqual(CalculationContext(candleSettings: CandleSettings(near: near)).cdldojiLookback(), 10)
    }
}
