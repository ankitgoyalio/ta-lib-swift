// Oldest-first access to bounded stream history. Peeks read the retained
// samples alongside the proposed observation without copying the buffer.
struct RollingWindow<Element: Sendable>: Sendable {
    private(set) var count = 0
    private var start = 0
    private var elements: [Element] = []
    let capacity: Int

    init(capacity: Int) {
        self.capacity = capacity
        elements.reserveCapacity(capacity)
    }

    subscript(index: Int) -> Element {
        let position = start + index
        return elements[position < capacity ? position : position - capacity]
    }

    mutating func append(_ element: Element) {
        if count < capacity {
            elements.append(element)
            count += 1
        } else if capacity > 0 {
            elements[start] = element
            start += 1
            if start == capacity { start = 0 }
        }
    }
}
