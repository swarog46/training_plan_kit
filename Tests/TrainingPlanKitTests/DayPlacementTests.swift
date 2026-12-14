import XCTest
@testable import TrainingPlanKit

/// Where a curve plan puts its runs: no hole before race week, one long run a week, no hard
/// days back to back, and the longest easy run away from the long run.
final class DayPlacementTests: XCTestCase {
    private let catalog = loadSampleCatalog()
    private let cal = Calendar.current
    private let start = Calendar.current.date(from: DateComponents(year: 2027, month: 1, day: 4))!   // a Monday

    private func day(_ n: Int) -> Date { cal.date(byAdding: .day, value: n, to: start)! }
    private func weekday(_ d: Date) -> Int { cal.component(.weekday, from: d) - 1 }
    private func gap(_ a: Date, _ b: Date) -> Int { cal.dateComponents([.day], from: cal.startOfDay(for: a), to: cal.startOfDay(for: b)).day! }
    private func isHard(_ w: Workout) -> Bool {
        w.type != .race && (w.subtype.qualityRank != nil || [.raceRehearsalM, .raceRehearsalHM, .raceRehearsal10K, .progressiveLong].contains(w.subtype))
    }

    /// Every race weekday, a handful of schedules and lengths.
    private func plans(_ body: (PlanConfiguration, [WorkoutEvent], Date, String) -> Void) {
        let schedules: [(RunnerLevel, Int, [Int], Int)] = [
            (.intermediate, 10000, [1, 3, 6], 6), (.intermediate, 21097, [1, 3, 5, 6], 6), (.beginner, 5000, [0, 3], 0),
            (.advanced, 42195, [1, 2, 4, 5, 6], 6), (.advanced, 10000, [0, 1, 2, 4, 5], 0), (.intermediate, 42195, [2, 4, 6, 0], 0)]
        for (level, meters, days, long) in schedules {
            var c = PlanConfiguration.raceConfig(level: level, distanceMeters: meters)
            c.planner = .curve; c.trainingDays = days; c.longestWorkoutDay = long
            for weeks in [8, 12, 16] where meters < 42195 || weeks >= 12 {
                for raceDay in 0..<7 {
                    let race = day(weeks * 7 + raceDay - 7)
                    let e = createMarathonPlanV3(startDate: start, raceDate: race, from: catalog, planId: UUID(), config: c).sorted { $0.date < $1.date }
                    body(c, e, race, "\(level) \(meters) \(days) \(weeks)w race \(weekday(race))")
                }
            }
        }
    }

    /// A long-run day that isn't a training day (a stale setting) never adds a day: the plan runs on
    /// its training days only, the long run on the last of them.
    func testALongRunDayOffTheTrainingDaysAddsNoDay() {
        var c = PlanConfiguration.raceConfig(level: .intermediate, distanceMeters: 21097)
        c.planner = .curve; c.trainingDays = [1, 3, 5, 0]; c.longestWorkoutDay = 6
        let e = createMarathonPlanV3(startDate: start, raceDate: day(12 * 7 - 1), from: catalog, planId: UUID(), config: c)
        let off = e.filter { $0.workout.type != .race && !c.trainingDays.contains(weekday($0.date)) }
        XCTAssertTrue(off.isEmpty, "runs off the training days: \(off.map { ($0.date, $0.workout.subtype) })")
        XCTAssertTrue(e.contains { $0.workout.subtype.isLongRun }, "still a long run")
    }

    func testNoHoleBeforeRaceWeek() {
        plans { c, e, race, tag in
            let days = c.trainingDays.sorted()
            let longest = zip(days, days.dropFirst() + [days[0] + 7]).map { $1 - $0 }.max()!
            let tail = e.filter { gap($0.date, race) <= 24 }
            for (a, b) in zip(tail, tail.dropFirst()) where gap(b.date, race) > 3 {
                XCTAssertLessThanOrEqual(gap(a.date, b.date), longest + 1, "\(tag): nothing from \(gap(a.date, race)) to \(gap(b.date, race)) days out")
            }
        }
    }

    func testOneLongRunAWeekAndNoHardDaysBackToBack() {
        plans { _, e, race, tag in
            let longs = e.filter { $0.workout.subtype.isLongRun }
            for (a, b) in zip(longs, longs.dropFirst()) {
                XCTAssertGreaterThanOrEqual(gap(a.date, b.date), 5, "\(tag): long runs \(gap(a.date, race)) and \(gap(b.date, race)) days out")
            }
            for (a, b) in zip(e, e.dropFirst()) where gap(a.date, b.date) == 1 && isHard(a.workout) && isHard(b.workout) {
                XCTFail("\(tag): \(a.workout.subtype) then \(b.workout.subtype), \(gap(a.date, race)) days out")
            }
        }
    }

    /// The day before the long run is never the week's biggest run but one.
    func testTheLongestEasyRunIsNotOnTheEveOfTheLongRun() {
        plans { c, e, race, tag in
            let weeks = Dictionary(grouping: e.filter { gap($0.date, race) > 13 }) { gap(start, $0.date) / 7 }
            for (w, runs) in weeks {
                guard let long = runs.first(where: { $0.workout.subtype.isLongRun }),
                      let eve = runs.first(where: { gap($0.date, long.date) == 1 }), !isHard(eve.workout) else { continue }
                let others = runs.filter { $0.id != long.id && $0.id != eve.id && !isHard($0.workout) }
                guard let biggest = others.map(\.workout.duration).max() else { continue }
                XCTAssertLessThanOrEqual(eve.workout.duration, biggest, "\(tag) week \(w + 1): \(runs.map { "\(weekday($0.date)) \($0.workout.subtype.rawValue) \($0.workout.minutes)" })")
            }
        }
    }
}
