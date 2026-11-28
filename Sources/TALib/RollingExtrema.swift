/// The pinned T4 extrema transition keeps one candidate per direction.
struct RollingExtrema: Sendable {
    enum Direction: Sendable {
        case minimum
        case maximum

        func improves(_ incoming: Double, over current: Double) -> Bool {
            switch self {
            case .minimum: incoming < current
            case .maximum: incoming > current
            }
        }
    }

    struct Candidate: Sendable {
        let index: Int
        let value: Double
    }

    struct Result: Sendable {
        var min: Candidate?
        var max: Candidate?
    }

    private let firstOutput: Int
    private let newestOnRescan: Bool
    private let tracksMinimum: Bool
    private let tracksMaximum: Bool
    private var ring: [Double]
    private var result = Result()

    init(period: Int, firstIndex: Int = 0, minimum: Bool, maximum: Bool, newestOnRescan: Bool) {
        firstOutput = firstIndex + period - 1
        self.newestOnRescan = newestOnRescan
        tracksMinimum = minimum
        tracksMaximum = maximum
        ring = Array(repeating: 0, count: period)
    }

    func peek(_ value: Double, index: Int) -> Result {
        let first = index - ring.count + 1
        var next = Result()
        if tracksMinimum {
            next.min = candidate(.minimum, current: result.min, first: first, last: index, incoming: value)
        }
        if tracksMaximum {
            next.max = candidate(.maximum, current: result.max, first: first, last: index, incoming: value)
        }
        return next
    }

    mutating func update(_ value: Double, index: Int) -> Result? {
        let next = index >= firstOutput ? peek(value, index: index) : nil
        ring[index % ring.count] = value
        if let next { result = next }
        return next
    }

    private func candidate(_ direction: Direction, current: Candidate?, first: Int, last: Int, incoming: Double) -> Candidate {
        if let current, current.index >= first {
            if direction.improves(incoming, over: current.value) || incoming == current.value {
                return Candidate(index: last, value: incoming)
            }
            return current
        }

        // A rescan sees the pending observation without writing it to the ring.
        // Value streams keep the oldest tie. Index streams keep the newest.
        var best = Candidate(index: first, value: first == last ? incoming : ring[first % ring.count])
        if first == last { return best }
        for index in (first + 1)...last {
            let value = index == last ? incoming : ring[index % ring.count]
            if direction.improves(value, over: best.value) || (newestOnRescan && value == best.value) {
                best = Candidate(index: index, value: value)
            }
        }
        return best
    }
}

extension RollingExtrema.Direction {
    /// Pinned C Batch for MIN/MAX/MINMAX uses suffix and prefix blocks.
    /// Backward suffix scans keep the latest equal value, forward prefix scans
    /// keep the earliest, and combining equal halves keeps the older half.
    func batch(_ input: [Double], period: Int, range: ClosedRange<Int>) -> [Double] {
        var suffix = Array(repeating: 0.0, count: period)
        var result: [Double] = []
        result.reserveCapacity(range.count)
        var today = range.lowerBound
        while today <= range.upperBound {
            let block = today - period + 1
            var extreme = input[today]
            suffix[period - 1] = extreme
            for position in (0..<(period - 1)).reversed() {
                let value = input[block + position]
                if improves(value, over: extreme) { extreme = value }
                suffix[position] = extreme
            }
            result.append(suffix[0])

            let prefixCount = min(period - 1, range.upperBound - today)
            if prefixCount > 0 {
                extreme = input[today + 1]
                for position in 1...prefixCount {
                    let value = input[today + position]
                    if improves(value, over: extreme) { extreme = value }
                    let older = suffix[position]
                    result.append(improves(extreme, over: older) ? extreme : older)
                }
            }
            today += period
        }
        return result
    }
}
