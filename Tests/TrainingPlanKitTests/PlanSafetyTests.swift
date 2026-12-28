import XCTest
@testable import TrainingPlanKit

/// What a runner can pick at setup and still get a safe plan: any race weekday, days in a row, gentler.
final class PlanSafetyTests: XCTestCase {
    private let catalog = loadSampleCatalog()
    private let cal = Calendar.current
    private let start = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 28))!   // a Monday

    private func plan(_ c: PlanConfiguration, raceIn days: Int) -> [WorkoutEvent] {
        createMarathonPlanV3(startDate: start, raceDate: cal.date(byAdding: .day, value: days, to: start)!, from: catalog, planId: UUID(), config: c)
    }
    private func gap(_ a: Date, _ b: Date) -> Int { cal.dateComponents([.day], from: cal.startOfDay(for: a), to: cal.startOfDay(for: b)).day! }
    private func configs(_ body: (PlanConfiguration, String) -> Void) {
        for level in [RunnerLevel.beginner, .intermediate, .advanced] {
            for meters in [5000, 10000, 21097, 42195] {
                var c = PlanConfiguration.raceConfig(level: level, distanceMeters: meters); c.planner = .curve
                body(c, "\(level) \(meters)")
            }
        }
    }

    /// The setup screen's own race date is a Monday: a beginner's race week still has running in it.
    func testRaceWeekIsNeverEmpty() {
        configs { c, tag in
            for sunday in [false, true] {
                var c = c
                if sunday { c.trainingDays = c.trainingDays.map { $0 == 6 ? 0 : $0 }.sorted(); c.longestWorkoutDay = 0 }
                for raceIn in 56...62 {
                    let e = plan(c, raceIn: raceIn), race = e.last!.date
                    let last = e.filter { $0.workout.type != .race }.last!
                    // Two days a week, one of them the race's: the other is all there is.
                    let raceTakesADay = c.trainingDays.contains(cal.component(.weekday, from: race) - 1)
                    XCTAssertLessThanOrEqual(gap(last.date, race), raceTakesADay && c.trainingDays.count == 2 ? 5 : 4, "\(tag) sunday \(sunday) race in \(raceIn): last run")
                    XCTAssertGreaterThanOrEqual(gap(last.date, race), 1)
                    for x in e where (1...2).contains(gap(x.date, race)) { XCTAssertLessThanOrEqual(x.workout.minutes, 40, "\(tag) \(raceIn): \(x.workout.title)") }
                }
            }
        }
    }

    /// Training days all in a row: still no two hard sessions back to back.
    func testDaysInARowKeepHardDaysApart() {
        configs { c, tag in
            let n = c.trainingDays.count
            for days in [Array(1...n), Array((7 - n)...6), Array((8 - n)...6) + [0]] {
                var c = c; c.trainingDays = days.sorted(); c.longestWorkoutDay = days.last!
                for raceIn in [55, 97] {
                    let e = plan(c, raceIn: raceIn)
                    for (a, b) in zip(e, e.dropFirst()) where gap(a.date, b.date) == 1 && a.workout.subtype.qualityRank != nil && b.workout.subtype.qualityRank != nil
                        && !a.workout.subtype.isLongRun && !b.workout.subtype.isLongRun {
                        XCTFail("\(tag) \(days) race in \(raceIn): \(a.workout.title) then \(b.workout.title), \(gap(a.date, e.last!.date)) days out")
                    }
                }
            }
        }
    }

    /// Gentler is never a steeper climb than standard, and never a run under 20 minutes.
    func testGentlerIsGentler() {
        func climb(_ e: [WorkoutEvent]) -> Int {
            let longs = e.filter { $0.workout.subtype.isLongRun }.map(\.workout.minutes)
            return longs.indices.dropFirst().map { longs[$0] - longs[max(0, $0 - 4)..<$0].max()! }.max() ?? 0
        }
        var all: [(PlanConfiguration, String)] = []
        configs { all.append(($0, $1)) }
        for p in [PlanConfiguration.competitive5Default, .competitive10Default, .competitive21Default, .competitive42Default, .intermediate50Default, .advanced50Default] {
            var c = p; c.planner = .curve; all.append((c, "\(c.runnerLevel) \(c.distance)"))
        }
        for (c, tag) in all {
            for weeks in [6, 8, 12, 16, 24] {
                let standard = plan(c, raceIn: weeks * 7 - 1), gentler = plan(c.with(.gentler), raceIn: weeks * 7 - 1)
                XCTAssertLessThanOrEqual(climb(gentler), climb(standard) + 5, "\(tag) \(weeks)w: long-run climb")
                for x in gentler where x.workout.type != .race {
                    XCTAssertGreaterThanOrEqual(x.workout.minutes, 20, "\(tag) \(weeks)w: \(x.workout.title)")
                    XCTAssertEqual(Double(x.workout.duration), x.workout.intervals.reduce(0) { $0 + $1.duration }, accuracy: 1, "\(tag): \(x.workout.title)")
                }
            }
        }
    }

    /// The plan pages list the runs a plan has: every one of them, and no other.
    func testThePlanPagesListTheRunsPlansHave() {
        typealias C = PlanConfiguration
        func three(_ m: Int) -> [C] { [.beginner, .intermediate, .advanced].map { C.raceConfig(level: $0, distanceMeters: m) } }
        let pages: [(PlanCategory, [C])] = [
            (.fiveK, three(5000)), (.tenK, three(10000)), (.halfMarathon, three(21097)), (.marathon, three(42195)),
            (.fifteenK, [.beginner15Default, .intermediate15Default, .advanced15Default]), (.tenMile, [.beginner10MiDefault, .intermediate10MiDefault, .advanced10MiDefault]),
            (.thirtyK, [.intermediate30Default, .advanced30Default]), (.fiftyK, [.intermediate50Default, .advanced50Default]),
            (.fiveKCompetitive, [.competitive5Default]), (.tenKCompetitive, [.competitive10Default]),
            (.halfMarathonCompetitive, [.competitive21Default]), (.marathonCompetitive, [.competitive42Default]),
            (.maintenance, [.maintenanceBeginner, .maintenanceIntermediate, .maintenanceAdvanced]),
            (.shortRuns, [.shortRunsBeginner, .shortRunsIntermediate, .shortRunsAdvanced]), (.vo2max, [.vo2maxBeginner, .vo2maxIntermediate, .vo2maxAdvanced])]
        for (page, configs) in pages {
            var made: Set<WorkoutSubtype> = []
            for var c in configs {
                c.planner = .curve
                for weeks in page == .vo2max ? [8] : [8, 12, 16, 20, 24] {
                    for x in plan(c, raceIn: weeks * 7 - 1) where x.workout.type != .race {
                        made.insert([.steadyLong, .progressiveLong].contains(x.workout.subtype) ? .long : x.workout.subtype)
                    }
                }
            }
            let listed = Set(page.preferredWorkoutTypes)
            XCTAssertEqual(listed.subtracting(made).map(\.rawValue).sorted(), [], "\(page) lists runs no plan has")
            XCTAssertEqual(made.subtracting(listed).subtracting([.mediumLong]).map(\.rawValue).sorted(), [], "\(page) has runs it doesn't list")
        }
    }

    /// The 50K promises back-to-back days: its longest easy run on the eve of the long run.
    func testAnUltraRunsBackToBack() {
        for var c in [PlanConfiguration.intermediate50Default, .advanced50Default] {
            c.planner = .curve
            let e = plan(c, raceIn: 20 * 7 - 1)
            var pairs = 0
            for (a, b) in zip(e, e.dropFirst()) where gap(a.date, b.date) == 1 && b.workout.subtype == .steadyLong && a.workout.minutes >= 45 { pairs += 1 }
            XCTAssertGreaterThanOrEqual(pairs, 6, "\(c.runnerLevel)")
        }
    }

    /// A plan that starts from what the runner runs now: no leap from it, never an absurd week.
    func testAStartFromCurrentRunningIsSafe() {
        configs { c, tag in
            for (week, long) in [(3, 10), (30, 30), (70, 40), (150, 60), (300, 100), (700, 200)] {
                for weeks in [6, 12, 20] {
                    var c = c; c.currentRunning = (week, long)
                    let e = plan(c, raceIn: weeks * 7 - 1).filter { $0.workout.type != .race }
                    var standard = c; standard.currentRunning = nil
                    let peak = plan(standard, raceIn: weeks * 7 - 1).filter { $0.workout.type != .race }
                    func minutes(_ e: [WorkoutEvent]) -> [Int] { (0..<weeks).map { w in e.filter { gap(start, $0.date) / 7 == w }.reduce(0) { $0 + $1.workout.minutes } } }
                    let m = minutes(e), s = minutes(peak)
                    XCTAssertLessThanOrEqual(m.max()!, Int(Double(s.max()!) * 1.3) + 10, "\(tag) \(weeks)w from \(week)/\(long): \(m) vs \(s)")
                    XCTAssertLessThanOrEqual(m[0], max(s[0], week) + 15, "\(tag) \(weeks)w from \(week)/\(long): first week \(m) vs \(s)")
                    for w in 1..<(weeks - 1) {
                        let before = m[max(0, w - 3)..<w].max()!
                        XCTAssertLessThanOrEqual(m[w], Int(Double(before) * 1.3) + 10, "\(tag) \(weeks)w from \(week)/\(long) week \(w + 1): \(m)")
                    }
                    for x in e { XCTAssertGreaterThanOrEqual(x.workout.minutes, 10, "\(tag) from \(week): \(x.workout.title)") }
                }
            }
        }
    }

    /// 5K and 10K plans from eight weeks have one time trial, with weeks left to use its result,
    /// no hard session next to it, and no others in the plan.
    func testFiveAndTenKHaveOneTimeTrial() {
        for level in [RunnerLevel.beginner, .intermediate, .advanced, .competitive] {
            for meters in [5000, 10000, 21097] {
                var c = level != .competitive ? PlanConfiguration.raceConfig(level: level, distanceMeters: meters)
                    : meters == 5000 ? .competitive5Default : meters == 10000 ? .competitive10Default : .competitive21Default
                c.planner = .curve
                for hard in [false, true] {
                    if hard { c = c.with(PlanOptions(intensity: .harder, curve: true)) }
                    for weeks in [5, 8, 9, 10, 11, 12, 13, 14, 16, 20, 30] {
                        let tag = "\(level) \(meters) \(weeks) weeks harder \(hard)"
                        let e = plan(c, raceIn: weeks * 7 - 1), trials = e.filter { $0.workout.subtype == .timeTrial }
                        guard level != .competitive, meters <= 10000, weeks >= 8 else { XCTAssertTrue(trials.isEmpty, tag); continue }
                        XCTAssertEqual(trials.count, 1, tag)
                        guard let trial = trials.first else { continue }
                        XCTAssertGreaterThanOrEqual(gap(trial.date, e.last!.date), 18, tag)
                        XCTAssertGreaterThanOrEqual(gap(e[0].date, trial.date), 14, tag)
                        XCTAssertEqual(trial.workout.intervals.filter { $0.type == .work }.count, 1, tag)
                        for x in e where abs(gap(x.date, trial.date)) == 1 { XCTAssertNil(x.workout.subtype.qualityRank, "\(tag): \(x.workout.title)") }
                    }
                }
            }
        }
    }
}
