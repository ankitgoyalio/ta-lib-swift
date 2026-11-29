// Replay a volume kernel from the anchor selected by the pinned Batch body.
func replayVolume<Output>(
    range: ClosedRange<Int>, lookback: Int, update: (Int, Int) -> Output?
) -> [Output] {
    let seed = range.lowerBound - lookback
    var values: [Output] = []
    values.reserveCapacity(range.count)
    for index in seed...range.upperBound {
        let result = update(index, index - seed)
        if index >= range.lowerBound { values.append(result!) }
    }
    return values
}
