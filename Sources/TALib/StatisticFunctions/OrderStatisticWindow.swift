// The pinned MEDIAN and PERCENTILE keep retained observations in age order
// and in stable value order. The ordering of equal values preserves signed zero.
struct OrderStatisticWindow: Sendable {
    private var history: RollingWindow<Double>
    private var ordered: [Double] = []

    init(retaining count: Int) {
        history = RollingWindow(capacity: count)
    }

    var isReady: Bool { history.count == history.capacity }

    func selecting(_ incoming: Double, lower: Int, upper: Int) -> Double {
        let position = upperBound(incoming)
        let low = value(at: lower, inserting: incoming, at: position)
        guard upper != lower else { return low }
        let high = value(at: upper, inserting: incoming, at: position)
        return (low + high) / 2.0
    }

    mutating func append(_ incoming: Double) {
        if !isReady {
            history.append(incoming)
            if isReady {
                ordered = (0..<history.count).map { history[$0] }.sorted()
            }
            return
        }

        let departing = history[0]
        let insertion = upperBound(incoming)
        let removal = lowerBound(departing)
        if removal < insertion {
            for index in removal..<(insertion - 1) {
                ordered[index] = ordered[index + 1]
            }
            ordered[insertion - 1] = incoming
        } else {
            for index in stride(from: removal, to: insertion, by: -1) {
                ordered[index] = ordered[index - 1]
            }
            ordered[insertion] = incoming
        }
        history.append(incoming)
    }

    private func value(at rank: Int, inserting incoming: Double, at position: Int) -> Double {
        if rank < position { return ordered[rank] }
        if rank == position { return incoming }
        return ordered[rank - 1]
    }

    private func lowerBound(_ value: Double) -> Int {
        partitionPoint { $0 < value }
    }

    private func upperBound(_ value: Double) -> Int {
        partitionPoint { $0 <= value }
    }

    private func partitionPoint(where precedes: (Double) -> Bool) -> Int {
        var lower = 0
        var upper = ordered.count
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if precedes(ordered[middle]) {
                lower = middle + 1
            } else {
                upper = middle
            }
        }
        return lower
    }
}
