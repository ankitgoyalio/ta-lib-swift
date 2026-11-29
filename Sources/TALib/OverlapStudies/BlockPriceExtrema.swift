// The pinned block scans keep the open block's prefix bounds and the closed
// block's suffix bounds in one ring. A peek needs only the next suffix slot.
struct BlockPriceExtrema: Sendable {
    typealias Bounds = PriceExtrema.Bounds

    enum Ties: Sendable {
        case prefix
        case suffix
    }

    private let ties: Ties
    private let firstWindowUsesSuffix: Bool
    private var slots: [Bounds]
    private var position = 0
    private var hadFullBlock = false
    private var prefix = Bounds(high: 0, low: 0)

    init(period: Int, ties: Ties, firstWindowUsesSuffix: Bool = false) {
        self.ties = ties
        self.firstWindowUsesSuffix = firstWindowUsesSuffix
        slots = Array(repeating: prefix, count: period)
    }

    private func keeping(_ current: Bounds, over candidate: Bounds) -> Bounds {
        Bounds(high: candidate.high > current.high ? candidate.high : current.high,
               low: candidate.low < current.low ? candidate.low : current.low)
    }

    private func nextPrefix(_ bar: Bounds) -> Bounds {
        position == 0 ? bar : keeping(prefix, over: bar)
    }

    func peek(_ bar: Bounds) -> Bounds {
        let newest = nextPrefix(bar)
        if position == slots.count - 1 || !hadFullBlock { return newest }
        let older = slots[position + 1]
        return ties == .prefix ? keeping(newest, over: older) : keeping(older, over: newest)
    }

    mutating func update(_ bar: Bounds) -> Bounds? {
        let result = peek(bar)
        prefix = nextPrefix(bar)
        slots[position] = bar
        position += 1
        if position < slots.count { return hadFullBlock ? result : nil }

        var suffix = bar
        for index in (0..<(slots.count - 1)).reversed() {
            suffix = ties == .prefix
                ? keeping(suffix, over: slots[index])
                : keeping(slots[index], over: suffix)
            slots[index] = suffix
        }
        let useSuffix = firstWindowUsesSuffix && !hadFullBlock
        hadFullBlock = true
        position = 0
        return useSuffix ? suffix : result
    }
}
