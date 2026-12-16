import Foundation

/// Canonical, inclusive date runs. Even a multi-year task takes one run.
struct TodoDates: Hashable, Sendable, Codable {
    typealias Run = ClosedRange<LocalDay>
    let runs: [Run]

    init(_ ranges: [Run] = []) {
        var merged: [Run] = []
        for run in ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = merged.last, run.lowerBound <= last.upperBound.adding(days: 1) {
                merged[merged.count - 1] = last.lowerBound...max(last.upperBound, run.upperBound)
            } else {
                merged.append(run)
            }
        }
        runs = merged
    }

    init(start: LocalDay?, end: LocalDay?) {
        if let start, let end, start <= end { runs = [start...end] }
        else { runs = [] }
    }

    init(from decoder: Decoder) throws {
        self.init(try decoder.singleValueContainer().decode([Run].self))
    }

    func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        try value.encode(runs)
    }

    var first: LocalDay? { runs.first?.lowerBound }
    var last: LocalDay? { runs.last?.upperBound }
    var count: Int { runs.reduce(0) { $0 + $1.lowerBound.distance(to: $1.upperBound) + 1 } }
    var isMultiple: Bool { first != last }
    func contains(_ day: LocalDay) -> Bool { runs.contains { $0.contains(day) } }
    func overlaps(_ range: Run) -> Bool { runs.contains { $0.overlaps(range) } }

    func setting(_ range: Run, selected: Bool) -> Self {
        if selected { return Self(runs + [range]) }
        var next: [Run] = []
        for run in runs {
            guard run.overlaps(range) else { next.append(run); continue }
            if run.lowerBound < range.lowerBound {
                next.append(run.lowerBound...range.lowerBound.adding(days: -1))
            }
            if run.upperBound > range.upperBound {
                next.append(range.upperBound.adding(days: 1)...run.upperBound)
            }
        }
        return Self(next)
    }

    func shifted(by delta: Int) -> Self {
        Self(runs.map { $0.lowerBound.adding(days: delta)...$0.upperBound.adding(days: delta) })
    }
}
