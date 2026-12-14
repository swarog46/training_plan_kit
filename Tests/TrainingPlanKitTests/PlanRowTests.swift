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
                for weeks in 6...40 {
                    guard let rows = PlanRow.plan(c, weeks: weeks) else { continue }
                    count += 1
                    let tag = "\(c.runnerLevel.rawValue) \(c.distance) \(weeks)w", rest = rows.indices.filter { rows[$0].recovery }
                    let peak = rows.indices.max { rows[$0].minutes < rows[$1].minutes }!
                    if rows.count != weeks - 1 { notes.append("\(tag): \(rows.count) weeks") }
                    if let first = rest.first, first < 2 { notes.append("\(tag): recovery in week \(first + 1)") }
                    for (a, b) in zip(rest, rest.dropFirst()) where b - a < 3 { notes.append("\(tag): recovery weeks \(a + 1) and \(b + 1)") }
                    var run = 0
                    for i in 0...peak { run = rows[i].recovery ? 0 : run + 1; if run > (weeks > 24 ? 6 : 5) { notes.append("\(tag): week \(i + 1), \(run) without recovery") } }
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

    /// A plan starts from what the runner runs now, and grows safely from there.
    /// The week before race week is lighter than the plan's biggest week: the taper runs downhill.
    func testTheWeekBeforeRaceWeekIsLighter() {
        var configs: [PlanConfiguration] = [.beginner15Default, .intermediate15Default, .advanced15Default, .intermediate30Default, .advanced30Default,
                                            .intermediate50Default, .advanced50Default, .competitive5Default, .competitive10Default,
                                            .competitive21Default, .competitive42Default]
        for level in [RunnerLevel.beginner, .intermediate, .advanced] {
            for meters in [5000, 10000, 21097, 42195] { configs.append(.raceConfig(level: level, distanceMeters: meters)) }
        }
        for var c in configs {
            c.planner = .curve
            for weeks in 4...40 {
                guard let rows = PlanRow.plan(c, weeks: weeks), rows.count >= 3 else { continue }
                let peak = rows.dropLast().map(\.minutes).max()!
                XCTAssertLessThan(rows.last!.minutes, peak, "\(c.runnerLevel.rawValue) \(c.distance) \(weeks)w: \(rows.map(\.minutes))")
                // Nor up from the week before it, unless that one is a marked recovery week.
                let before = rows[rows.count - 2]
                if !before.recovery {
                    XCTAssertLessThanOrEqual(rows.last!.minutes, before.minutes, "\(c.runnerLevel.rawValue) \(c.distance) \(weeks)w: up into race week \(rows.map(\.minutes))")
                }
            }
        }
    }

    func testPlansStartFromCurrentRunning() {
        for (level, meters, weeks) in [(RunnerLevel.beginner, 10000, 12), (.beginner, 21097, 14), (.intermediate, 21097, 14), (.intermediate, 42195, 18), (.advanced, 42195, 18), (.advanced, 5000, 12)] {
            var c = PlanConfiguration.raceConfig(level: level, distanceMeters: meters); c.planner = .curve
            let usual = PlanRow.plan(c, weeks: weeks)!
            for share in [0.3, 0.5, 0.75, 1.0, 1.2, 1.5] {
                var mine = c
                let now = Int(Double(PlanRow.minutes(usual[0], c)) * share)
                mine.currentRunning = (week: now, longRun: Int(Double(usual[0].long) * share))
                let rows = PlanRow.plan(mine, weeks: weeks)!, tag = "\(level.rawValue) \(meters) at \(share)"
                XCTAssertEqual(rows.count, usual.count, tag)
                if share == 1 { XCTAssertEqual(rows.map(\.minutes), usual.map(\.minutes), tag); continue }
                for i in 1..<rows.count where !rows[i].recovery {
                    let before = rows[..<i].last { !$0.recovery } ?? rows[i]
                    XCTAssertLessThanOrEqual(Double(rows[i].minutes), Double(before.minutes) * 1.2, "\(tag) week \(i + 1)")
                }
                XCTAssertLessThan(Double(rows.last!.minutes), Double(rows.map(\.minutes).max()!) * 0.9, "\(tag): tapers")
                if share < 1 {
                    XCTAssertLessThanOrEqual(Double(rows[0].minutes), max(Double(usual[0].minutes) * 0.4, Double(usual[0].minutes) * share * 1.2), tag)
                    for (a, b) in zip(rows, usual) { XCTAssertLessThanOrEqual(a.minutes, b.minutes, tag) }
                } else {
                    XCTAssertGreaterThan(rows[0].minutes, usual[0].minutes, tag)
                    XCTAssertLessThanOrEqual(Double(rows.map(\.minutes).max()!), Double(usual.map(\.minutes).max()!) * 1.25, tag)
                }
            }
        }
    }

    /// The base weeks of a very long plan do not repeat.
    func testLongPlansDoNotRepeat() {
        var c = PlanConfiguration.competitive21Default; c.planner = .curve
        for c in [c, { var x = PlanConfiguration.raceConfig(level: .beginner, distanceMeters: 5000); x.planner = .curve; return x }()] {
            let rows = PlanRow.plan(c, weeks: 32)!
            for i in 4..<14 where !rows[i].recovery && !rows[i - 4].recovery && !rows[i].hard.isEmpty {
                let a = rows[i], b = rows[i - 4]
                XCTAssertFalse(a.minutes == b.minutes && a.hard.map(\.kind) == b.hard.map(\.kind) && a.hard.map(\.reps) == b.hard.map(\.reps), "week \(i + 1)")
            }
        }
    }
}
