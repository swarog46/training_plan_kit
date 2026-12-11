import XCTest
@testable import TrainingPlanKit

/// Easier works on every plan there is: gentler weeks and slower paces.
final class PlanEaseTests: XCTestCase {
    private let catalog = loadSampleCatalog()
    private let cal = Calendar.current

    private var plans: [(name: String, config: PlanConfiguration, weeks: Int)] {
        var out: [(String, PlanConfiguration, Int)] = [
            ("C25K", .couchTo5K, 9), ("walk", .walkToRun, 6), ("5 to 10", .fiveToTenK, 8), ("return", .returnToRunning, 4),
            ("maint b", .maintenanceBeginner, 12), ("maint i", .maintenanceIntermediate, 12), ("maint a", .maintenanceAdvanced, 12),
            ("short b", .shortRunsBeginner, 12), ("short i", .shortRunsIntermediate, 12), ("short a", .shortRunsAdvanced, 12),
            ("vo2 b", .vo2maxBeginner, 8), ("vo2 i", .vo2maxIntermediate, 8), ("vo2 a", .vo2maxAdvanced, 8),
            ("15K b", .beginner15Default, 12), ("15K i", .intermediate15Default, 12), ("15K a", .advanced15Default, 12),
            ("10mi b", .beginner10MiDefault, 12), ("30K i", .intermediate30Default, 16), ("30K a", .advanced30Default, 16),
            ("50K i", .intermediate50Default, 18), ("50K a", .advanced50Default, 18),
            ("pro 21", .competitive21Default, 14), ("pro 42", .competitive42Default, 18)]
        for (level, name) in [(RunnerLevel.beginner, "b"), (.intermediate, "i"), (.advanced, "a")] {
            for (meters, weeks) in [(5000, 8), (10000, 10), (21097, 14), (42195, 18)] {
                out.append(("\(meters) \(name)", .raceConfig(level: level, distanceMeters: meters), weeks))
            }
        }
        return out.map { var c = $0.1; c.planner = .curve; return ($0.0, c, $0.2) }
    }

    private func events(_ c: PlanConfiguration, _ weeks: Int) -> [WorkoutEvent] {
        let start = cal.date(from: DateComponents(year: 2027, month: 1, day: 4))!
        return createMarathonPlanV3(startDate: start, raceDate: cal.date(byAdding: .day, value: weeks * 7 - 1, to: start)!,
                                    from: catalog, planId: UUID(), config: c).sorted { $0.date < $1.date }
    }

    private func steps(_ w: Workout) -> Int64 { Int64(w.intervals.reduce(0) { $0 + $1.duration }.rounded()) }
    private func running(_ e: [WorkoutEvent]) -> Double { e.flatMap(\.workout.intervals).filter { $0.type == .work }.reduce(0) { $0 + $1.duration } }

    func testEveryPlanHasAGentlerSettingThatIsEasier() {
        for plan in plans {
            XCTAssertTrue(plan.config.intensities.contains(.gentler), plan.name)
            let usual = events(plan.config, plan.weeks), gentle = events(plan.config.with(.gentler), plan.weeks)
            XCTAssertEqual(usual.map(\.date), gentle.map(\.date), "\(plan.name): same days")
            XCTAssertNotEqual(usual.map(\.workout.key), gentle.map(\.workout.key), "\(plan.name): something changed")
            let load = { (e: [WorkoutEvent]) in e.reduce(0) { $0 + $1.workout.trainingLoad } }
            if plan.config.writtenProtocol == nil {
                let share = Double(load(gentle)) / Double(load(usual))
                print("ease", plan.name, String(format: "%.2f", share), "minutes", usual.reduce(0) { $0 + $1.workout.minutes }, gentle.reduce(0) { $0 + $1.workout.minutes })
                XCTAssertTrue((0.75...0.96).contains(share), "\(plan.name) \(share)")
            } else {
                XCTAssertLessThanOrEqual(running(gentle), running(usual) + 1, plan.name)
                XCTAssertEqual(usual.last!.workout.key, gentle.last!.workout.key, "\(plan.name): the goal session stays")
                print("ease", plan.name, gentle.map(\.workout.title))
            }
            for g in gentle { XCTAssertEqual(steps(g.workout), g.workout.duration, "\(plan.name) \(g.workout.title)") }
            // Sessions may swap days within a week, so weeks are compared, not days.
            let before = weeks(usual), after = weeks(gentle)
            for week in before.keys where plan.config.writtenProtocol == nil && !plan.config.isCouchTo5K {
                let minutes = { (e: [WorkoutEvent]) in e.reduce(0) { $0 + $1.workout.minutes } }
                XCTAssertLessThanOrEqual(minutes(after[week]!), minutes(before[week]!), "\(plan.name) week \(week)")
                XCTAssertEqual(Set(after[week]!.map(\.workout.id)).count, after[week]!.count, "\(plan.name) week \(week): own ids")
            }
        }
    }

    private func weeks(_ e: [WorkoutEvent]) -> [Int: [WorkoutEvent]] {
        Dictionary(grouping: e) { cal.dateComponents([.day], from: cal.startOfDay(for: e[0].date), to: cal.startOfDay(for: $0.date)).day! / 7 }
    }

    func testEasingAStoredPlanMatchesRegeneratingIt() {
        for plan in plans {
            let usual = events(plan.config, plan.weeks)
            let eased = PlanEase.gentler(usual, level: plan.config.runnerLevel, from: usual[0].date)
            let regenerated = events(plan.config.with(.gentler), plan.weeks)
            let mine = weeks(eased), theirs = weeks(regenerated)
            let same = mine.keys.reduce(0) { total, week in
                total + Set(mine[week]!.map(\.workout.key)).intersection(theirs[week]!.map(\.workout.key)).count
            }
            XCTAssertGreaterThanOrEqual(Double(same), Double(mine.values.reduce(0) { $0 + Set($1.map(\.workout.key)).count }) * 0.9, plan.name)
        }
    }

    func testOnlyWhatIsLeftIsEased() {
        let plan = plans.first { $0.name == "15K b" }!
        var all = events(plan.config, plan.weeks)
        let middle = all[all.count / 2].date
        for i in all.indices where all[i].date < middle { all[i].isCompleted = true }
        for eased in [PlanEase.gentler(all, level: .beginner, from: middle), PlanEase.paces(all, by: 5, from: middle)] {
            XCTAssertEqual(eased.filter { $0.date < middle }.map(\.workout.key), all.filter { $0.date < middle }.map(\.workout.key))
            XCTAssertEqual(eased.map(\.id), all.map(\.id))
        }
    }

    func testPacesMoveByExactlyWhatWasAsked() {
        for plan in plans where plan.config.writtenProtocol == nil {
            let usual = events(plan.config, plan.weeks)
            let paced = PaceZoneConverter.applyPaceProgression(
                to: usual, racePace: 330, conversationalPace: 400, speedPace: 310, config: .intermediate,
                startDate: usual[0].date, endDate: usual.last!.date, raceDistanceMeters: Int(plan.config.distance),
                isCompetitive: plan.config.runnerLevel == .competitive)
            for offset in [10, -7] {
                let moved = PlanEase.paces(paced, by: offset, from: usual[0].date)
                var seen = 0
                for (a, b) in zip(paced, moved) {
                    XCTAssertEqual(a.workout.id, b.workout.id)
                    for (x, y) in zip(a.workout.intervals, b.workout.intervals) {
                        guard case .paceTarget(let p, let r) = x.target, case .paceTarget(let q, let s) = y.target else { continue }
                        XCTAssertEqual(Double(q) * s, Double(p) * r + Double(offset), accuracy: 0.6, plan.name)
                        seen += 1
                    }
                }
                XCTAssertGreaterThan(seen, 0, plan.name)
            }
        }
    }

    func testClassicPlansAreUntouched() {
        XCTAssertEqual(PlanConfiguration.raceConfig(level: .beginner, distanceMeters: 10000).intensities, [])
        XCTAssertFalse(PlanConfiguration.raceConfig(level: .advanced, distanceMeters: 10000).with(.gentler).isGentler)
    }
}
