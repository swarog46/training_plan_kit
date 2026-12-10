import XCTest
@testable import TrainingPlanKit

/// The written-out race plans: every table reads, and every length fits its weeks.
final class PlanRowTests: XCTestCase {
    private let distances = [5000, 10000, 15000, 16093, 21097, 30000, 42195, 50000]

    func testEveryLengthHasItsWeeksAndStaysSmooth() {
        XCTAssertEqual(planTables.count, 23)
        for level in [RunnerLevel.beginner, .intermediate, .advanced, .competitive] {
            for meters in distances {
                var config = PlanConfiguration.raceConfig(level: level, distanceMeters: meters)
                config.planner = .curve
                for weeks in 5...24 {
                    guard let rows = PlanRow.plan(config, weeks: weeks) else { continue }
                    XCTAssertEqual(rows.count, weeks - 1, "\(level) \(meters) \(weeks)w")
                    var best = rows[0].minutes
                    for row in rows {
                        XCTAssertLessThanOrEqual(Double(row.minutes), Double(best) * 1.25, "\(level) \(meters) \(weeks)w")
                        XCTAssertLessThan(row.long, row.minutes)
                        XCTAssertLessThanOrEqual(row.hard.count + (row.longFast == nil ? 0 : 1), 2)
                        best = max(best, row.minutes)
                    }
                }
            }
        }
    }
}
