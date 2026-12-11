import XCTest
@testable import TrainingPlanKit

/// Predicted gains stay believable for the running a plan holds.
final class PlanGainTests: XCTestCase {
    func testGoalsAreRealistic() {
        for (level, fitness) in [(RunnerLevel.beginner, 30.0), (.intermediate, 42), (.advanced, 52)] {
            for (meters, weeks) in [(5000, 8), (10000, 12), (21097, 14), (42195, 18)] {
                let now = VDOT(value: fitness), end = PlanGain.fitness(after: weeks, level: level, distanceMeters: meters, current: now)
                let before = Double(now.predictedTime(forDistanceMeters: meters)!), after = Double(end.predictedTime(forDistanceMeters: meters)!)
                let gain = 1 - after / before
                print("gain", level.rawValue, meters, weeks, Int(before), Int(after), String(format: "%.1f%%", gain * 100))
                XCTAssertTrue((0.005...0.06).contains(gain), "\(level) \(meters) \(gain)")
            }
        }
    }

    func testMoreTrainingAndMoreWeeksGainMore() {
        let now = VDOT(value: 40)
        XCTAssertLessThan(PlanGain.perWeek(.beginner, distanceMeters: 5000, current: now), PlanGain.perWeek(.beginner, distanceMeters: 42195, current: now))
        XCTAssertLessThan(PlanGain.perWeek(.beginner, distanceMeters: 10000, current: now), PlanGain.perWeek(.advanced, distanceMeters: 10000, current: now))
        XCTAssertLessThan(PlanGain.fitness(after: 8, level: .intermediate, distanceMeters: 21097, current: now).value,
                          PlanGain.fitness(after: 16, level: .intermediate, distanceMeters: 21097, current: now).value)
    }
}
