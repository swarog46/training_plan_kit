import XCTest
@testable import TrainingPlanKit

/// The 1.16 plans' threshold and interval paces stay with Daniels' for the runner's fitness.
final class CurvePaceTests: XCTestCase {
    func testThresholdAndIntervalsMatchDaniels() {
        for value in stride(from: 28.0, through: 56, by: 1) {
            let v = VDOT(value: value), five = v.fiveKPaceSecondsPerKm, ratios = PaceZoneConverter.trainingRatios(five)
            XCTAssertEqual(Double(five) * ratios.threshold, Double(v.paceAtVO2Fraction(0.88)), accuracy: 3, "threshold at VDOT \(value)")
            XCTAssertEqual(Double(five) * ratios.interval, Double(v.paceAtVO2Fraction(0.975)), accuracy: 3, "interval at VDOT \(value)")
        }
    }
}
