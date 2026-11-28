import TALib

func verifySharedBehavior() throws -> [String: Int] {
    try verifyDIVZeroDivisors()
    try verifyNonFiniteRealOptions()
    try verifyIBSNonFiniteHistory()
    return ["retCode": 0]
}

// The signed zero-divisor rows and controls from upstream test_div_zero.c.
private func verifyDIVZeroDivisors() throws {
    let numerator: [Double] = [0, 0, -0.0, -0.0, 1.5, -1.5, 1.5, -1.5, 0, -0.0, 6, -6]
    let denominator: [Double] = [0, -0.0, 0, -0.0, 0, 0, -0.0, -0.0, 4, 4, 3, 3]
    let expected: [Double] = [
        .nan, .nan, .nan, .nan, .infinity, -.infinity, -.infinity, .infinity, 0, -0.0, 2, -2,
    ]
    func matches(_ value: Double, _ reference: Double) -> Bool {
        reference.isNaN ? value.isNaN : value.bitPattern == reference.bitPattern
    }
    func check(_ result: BatchResult<[Double]>, range: ClosedRange<Int>) throws {
        guard result.outputOffset == range.lowerBound, result.values.count == range.count,
              zip(result.values, expected[range]).allSatisfy(matches) else {
            throw ServerError.catalogMismatch("DIV signed-zero output or alignment")
        }
    }

    let context = CalculationContext.default
    let full = 0...(expected.count - 1)
    let subrange = 3...8
    try check(context.div(numerator, denominator), range: full)
    try check(context.div(numerator, denominator, range: subrange), range: subrange)
    let filled = try context.openDIVAndFill(numerator, denominator)
    try check(filled.result, range: full)
    guard filled.stream.outputRange == full, matches(filled.stream.value, expected[full.upperBound]) else {
        throw ServerError.catalogMismatch("DIV OpenAndFill stream state")
    }
    var stream = try context.openDIV([4], [2])
    for index in full {
        let offset = index + 1
        let before = stream.value.bitPattern
        let range = stream.outputRange
        let preview = try stream.peek(numerator[index], denominator[index])
        guard matches(preview, expected[index]), stream.outputRange == range, stream.value.bitPattern == before else {
            throw ServerError.catalogMismatch("DIV signed-zero Peek at \(index)")
        }
        let committed = try stream.update(numerator[index], denominator[index])
        guard matches(committed, expected[index]), committed.bitPattern == stream.value.bitPattern,
              stream.outputRange == 0...offset else {
            throw ServerError.catalogMismatch("DIV signed-zero Update at \(index)")
        }
    }
}

// Upstream test_stream_finite.c probes NaN optional parameters at Open.
private func verifyNonFiniteRealOptions() throws {
    let context = CalculationContext.default
    let input = [10.0, 9, 11, 8]
    for invalid in [Double.nan, .infinity, -.infinity] {
        let calls: [(String, () throws -> Void)] = [
            ("optInNbDevDn", { _ = try context.bbandsLookback(period: 3, nbDevDn: invalid) }),
            ("optInNbDevDn", { _ = try context.bbands(input, period: 3, nbDevDn: invalid) }),
            ("optInNbDevDn", { _ = try context.openBBANDS(history: input, period: 3, nbDevDn: invalid) }),
            ("optInNbDevUp", { _ = try context.openBBANDS(history: input, period: 3, nbDevUp: invalid) }),
            ("optInNbDevDn", { _ = try context.openBBANDSAndFill(history: input, period: 3, nbDevDn: invalid) }),
        ]
        for (name, call) in calls {
            let expected = CalculationError.invalidParameter(name: name)
            do {
                try call()
                throw ServerError.catalogMismatch("BBANDS accepted a non-finite option")
            } catch let error as CalculationError where error == expected {}
        }
    }
}


// test_ibs.c includes a non-finite input that C passes through in batch.
// Swift rejects that observation at its public array boundaries.
private func verifyIBSNonFiniteHistory() throws {
    let context = CalculationContext.default
    let high = [100, 0, 100, 99, 100.0.nextUp, 100.0.nextUp, 101, -1, Double.nan]
    let low = [100.0, 0, 100, 101, 100, 100, 99, -3, 99]
    let close = [100, 0, 101, 100.5, 100, 100.0.nextUp, 102, -2.5, 100]
    let calls: [() throws -> Void] = [
        { _ = try context.ibs(high: high, low: low, close: close) },
        { _ = try context.openIBS(high: high, low: low, close: close) },
        { _ = try context.openIBSAndFill(high: high, low: low, close: close) },
    ]
    for call in calls {
        do {
            try call()
            throw ServerError.catalogMismatch("IBS accepted a non-finite input array")
        } catch let error as CalculationError where error == .nonFiniteInput(series: "inHigh", index: 8) {}
    }
}
