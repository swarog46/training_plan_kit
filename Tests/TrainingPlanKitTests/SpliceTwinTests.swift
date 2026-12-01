import XCTest
@testable import TrainingPlanKit

/// A week can hold the same template twice (two identical easy runs). The
/// splice matched (week, template) keys as a SET: both regenerated twins took
/// the first old event's id and date, so one day held two copies and the
/// other day's run was gone, and a kept twin hid its future twin. RunPlan 1.15
/// then trapped on the repeated id in the full-plan preview (2026-11-29).
final class SpliceTwinTests: XCTestCase {
    private let cal = Calendar.current

    private func racePace(_ v: VDOT, _ distance: Int) -> Int {
        switch distance {
        case 0..<7500: return v.fiveKPaceSecondsPerKm
        case 7500..<15000: return v.tenKPaceSecondsPerKm
        case 15000..<30000: return v.halfMarathonPaceSecondsPerKm
        default: return v.marathonPaceSecondsPerKm
        }
    }

    /// Real catalog and generator, every level and race distance, the offset
    /// door pressed across the plan (every third day, so every weekday comes
    /// up). Same process, so the regenerated structure is the stored one:
    /// ids stay unique, no old future workout loses its id, nothing vanishes.
    func testOffsetApplyKeepsEveryWorkoutOnce() {
        let catalog = loadSampleCatalog()
        XCTAssertFalse(catalog.isEmpty)
        let start = cal.startOfDay(for: Date())
        let weeks = 12
        let raceDay = cal.date(byAdding: .weekOfYear, value: weeks, to: start)!
        let levels: [(RunnerLevel, DifficultyLevel, PaceProgressionConfig)] = [
            (.beginner, .beginner, .beginner),
            (.intermediate, .intermediate, .intermediate),
            (.advanced, .advanced, .advanced)]
        var twinPlans = 0, applies = 0

        for (runner, difficulty, paces) in levels {
            for distance in [5000, 10000, 21097, 42195] {
                let config = PlanConfiguration.raceConfig(level: runner, distanceMeters: distance)
                let planId = UUID()
                let hr = createMarathonPlanV3(startDate: start, raceDate: raceDay, from: catalog,
                                              planId: planId, config: config)
                let vdot = VDOT(value: 42)
                let projected = vdot.projected(afterWeeks: weeks, perWeek: 0.25, adaptationCeiling: 6)
                let stored = PaceZoneConverter.applyPaceProgression(
                    to: hr, racePace: racePace(vdot, distance),
                    conversationalPace: vdot.easyPaceSecondsPerKm,
                    speedPace: vdot.fiveKPaceSecondsPerKm, config: paces,
                    startDate: start, endDate: raceDay,
                    racePaceEnd: racePace(projected, distance),
                    conversationalPaceEnd: projected.easyPaceSecondsPerKm,
                    speedPaceEnd: projected.fiveKPaceSecondsPerKm,
                    raceDistanceMeters: distance, isBeginner: runner == .beginner)

                var perKey: [String: Int] = [:]
                for e in stored {
                    let week = (cal.dateComponents([.day], from: start, to: cal.startOfDay(for: e.date)).day ?? 0) / 7
                    perKey["\(week)|\(e.workout.id)", default: 0] += 1
                }
                if perKey.values.contains(where: { $0 > 1 }) { twinPlans += 1 }

                for day in stride(from: 1, to: weeks * 7, by: 3) {
                    let asOf = cal.date(byAdding: .day, value: day, to: start)!
                    var events = stored
                    for i in events.indices where events[i].date < asOf { events[i].isCompleted = true }
                    let plan = Plan(id: planId, name: "Twins", startDate: start, endDate: raceDay,
                                    events: events, difficultyLevel: difficulty, raceDistance: distance)
                    guard let oldPlanned = PlanRecalculator.storedPlannedRacePace(plan, asOf: asOf),
                          let implied = VDOT.fromRacePace(secondsPerKm: oldPlanned + 5,
                                                          distanceMeters: distance)
                    else { continue }
                    var input = PlanRecalculator.Input(
                        plan: plan, currentVDOT: implied, asOf: asOf,
                        perWeek: 0.25, adaptationCeiling: 6, config: paces,
                        regenerate: { id, s, e in
                            createMarathonPlanV3(startDate: s, raceDate: e, from: catalog,
                                                 planId: id, config: config)
                        })
                    input.plannedRacePaceOverride = oldPlanned + 5
                    input.currentVDOTDerivedFromPlannedPace = true
                    let result = PlanRecalculator.recalculate(input)
                    applies += 1

                    let label = "\(runner) \(distance) m, applied on day \(day)"
                    let ids = result.events.map { $0.id }
                    XCTAssertEqual(Set(ids).count, ids.count, "\(label): an id repeats")
                    let kept = Set(ids)
                    let lost = plan.events.filter { !$0.isCompleted && $0.date >= asOf && !kept.contains($0.id) }
                    XCTAssertTrue(lost.isEmpty, "\(label): \(lost.count) future workout(s) lost their id")
                    XCTAssertEqual(result.events.count, plan.events.count, "\(label): workout count changed")
                }
            }
        }
        XCTAssertGreaterThan(twinPlans, 0, "the catalog must still produce a week with the same template twice")
        XCTAssertGreaterThan(applies, 300)
    }
}
