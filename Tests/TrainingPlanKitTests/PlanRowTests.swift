import XCTest
@testable import TrainingPlanKit

/// Every plan length is sensibly shaped, the ones between the written lengths too.
final class PlanRowTests: XCTestCase {
    func testEveryLengthIsWellShaped() {
        var count = 0, notes: [String] = []
        var configs: [PlanConfiguration] = [.beginner15Default, .intermediate15Default, .advanced15Default, .intermediate30Default, .advanced30Default,
                                            .intermediate50Default, .advanced50Default, .competitive21Default, .competitive42Default]
        for level in [RunnerLevel.beginner, .intermediate, .advanced] {
            for meters in [5000, 10000, 21097, 42195] { configs.append(.raceConfig(level: level, distanceMeters: meters)) }
        }
        for var c in configs {
            do {
                c.planner = .curve
                for weeks in 6...24 {
                    guard let rows = PlanRow.plan(c, weeks: weeks) else { continue }
                    count += 1
                    let tag = "\(c.runnerLevel.rawValue) \(c.distance) \(weeks)w", rest = rows.indices.filter { rows[$0].recovery }
                    let peak = rows.indices.max { rows[$0].minutes < rows[$1].minutes }!
                    if rows.count != weeks - 1 { notes.append("\(tag): \(rows.count) weeks") }
                    if let first = rest.first, first < 2 { notes.append("\(tag): recovery in week \(first + 1)") }
                    for (a, b) in zip(rest, rest.dropFirst()) where b - a < 3 { notes.append("\(tag): recovery weeks \(a + 1) and \(b + 1)") }
                    var run = 0
                    for i in 0...peak { run = rows[i].recovery ? 0 : run + 1; if run > 5 { notes.append("\(tag): week \(i + 1), \(run) without recovery") } }
                    for i in 1...max(1, peak) where i <= peak && !rows[i].recovery {
                        // Against the last full week: a recovery week is no base.
                        let before = rows[..<i].last { !$0.recovery }?.minutes ?? rows[i].minutes
                        if Double(rows[i].minutes) > Double(before) * 1.2 { notes.append("\(tag): week \(i + 1) jumps \(before) to \(rows[i].minutes)") }
                    }
                    if let last = rows.last, last.minutes >= rows[peak].minutes { notes.append("\(tag): no taper") }
                }
            }
        }
        print("lengths", count)
        for n in notes { print("shape", n) }
        XCTAssertTrue(notes.isEmpty, notes.prefix(5).joined(separator: "; "))
    }
}
