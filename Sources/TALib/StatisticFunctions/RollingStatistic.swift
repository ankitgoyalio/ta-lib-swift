// A pinned rolling recurrence with an initial history prefix and a window
// reader for rebasing. Batch reads the input directly. A stream retains only
// the prefix it needs for its next output.
protocol RollingStatisticState: Sendable {
    associatedtype Sample: Sendable
    init(period: Int)
    var lookback: Int { get }
    mutating func prime(sample: (Int) -> Sample)
    mutating func advance(sample: (Int) -> Sample) -> Double
}

struct RollingStatistic<State: RollingStatisticState>: Sendable {
    private var window: RollingWindow<State.Sample>
    private var state: State

    init(period: Int) {
        let state = State(period: period)
        self.state = state
        window = RollingWindow(capacity: state.lookback)
    }

    static func batch(period: Int, range: ClosedRange<Int>, sample: (Int) -> State.Sample) -> [Double] {
        var state = State(period: period)
        let lag = state.lookback
        let seed = range.lowerBound - lag
        state.prime { sample(seed + $0) }
        return range.map { index in
            state.advance { sample(index - lag + $0) }
        }
    }

    func peek(_ observation: State.Sample) -> Double {
        var candidate = state
        return candidate.advance { $0 == window.count ? observation : window[$0] }
    }

    mutating func update(_ observation: State.Sample) -> Double? {
        if window.count < window.capacity {
            window.append(observation)
            if window.count == window.capacity {
                state.prime { window[$0] }
            }
            return nil
        }
        let value = state.advance { $0 == window.count ? observation : window[$0] }
        window.append(observation)
        return value
    }
}

struct StatisticalPair: Sendable {
    var x: Double = 0
    var y: Double = 0
}

// BETA and CORREL differ in which observation they measure and when they
// rebuild. Both carry the same five shifted bivariate sums.
struct BivariateMoments: Sendable {
    var x = 0.0
    var y = 0.0
    var xx = 0.0
    var yy = 0.0
    var xy = 0.0

    mutating func add(_ pair: StatisticalPair) {
        x += pair.x
        y += pair.y
        xx += pair.x * pair.x
        yy += pair.y * pair.y
        xy += pair.x * pair.y
    }

    mutating func remove(_ pair: StatisticalPair) {
        x -= pair.x
        y -= pair.y
        xx -= pair.x * pair.x
        yy -= pair.y * pair.y
        xy -= pair.x * pair.y
    }
}
