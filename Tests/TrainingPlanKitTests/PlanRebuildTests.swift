import XCTest
@testable import TrainingPlanKit

/// After a lot of missed runs the rest of the plan changes shape, on every kind of plan.
final class PlanRebuildTests: XCTestCase {
    private let catalog = loadSampleCatalog()
    private let cal = Calendar.current
    private let start = Calendar.current.date(from: DateComponents(year: 2027, month: 1, day: 4))!

    private func day(_ n: Int) -> Date { cal.date(byAdding: .day, value: n, to: start)! }
    private func events(_ c: PlanConfiguration, _ weeks: Int) -> [WorkoutEvent] {
        createMarathonPlanV3(startDate: start, raceDate: day(weeks * 7 - 1), from: catalog, planId: UUID(), config: c).sorted { $0.date < $1.date }
    }
    /// The plan on day `today`, its last `lost` days not run.
    private func stopped(_ e: [WorkoutEvent], today: Int, lost: Int) -> [WorkoutEvent] {
        e.map { var x = $0; x.isCompleted = $0.date < day(today - lost); return x }
    }
    private func weekly(_ e: [WorkoutEvent], from: Date) -> [Int] {
        let left = e.filter { $0.date >= from && $0.workout.type != .race }
        let by = Dictionary(grouping: left) { cal.dateComponents([.day], from: start, to: cal.startOfDay(for: $0.date)).day! / 7 }
        return by.keys.sorted().map { by[$0]!.reduce(0) { $0 + $1.workout.minutes } }
    }
    private func race(_ level: RunnerLevel, _ meters: Int) -> PlanConfiguration {
        var c = PlanConfiguration.raceConfig(level: level, distanceMeters: meters); c.planner = .curve; return c
    }
    private func curve(_ c: PlanConfiguration) -> PlanConfiguration { var c = c; c.planner = .curve; return c }

    func testAdviceFollowsWhatWasMissed() {
        let c = race(.intermediate, 21097), e = events(c, 14)
        func advice(_ lost: Int) -> PlanRebuild.Advice { PlanRebuild.report(stopped(e, today: 42, lost: lost), config: c, today: day(42)).advice }
        XCTAssertEqual(advice(0), .keep)
        XCTAssertEqual(advice(4), .keep)
        XCTAssertEqual(advice(9), .easeBack)
        XCTAssertEqual(advice(15), .rebuild)
        XCTAssertNil(PlanRebuild.report(stopped(e, today: 42, lost: 15), config: c, today: day(42)).fewerDays, "a break is not a habit")
    }

    /// Runs that take a hard session's place aim for the same as the plan's own easy runs: a
    /// zone by heart rate, and one easy pace by pace.
    func testEasyRunsOfTheWayBackAreLikeThePlansOwn() {
        for meters in [5000, 10000, 21097, 42195] {
            for level in [RunnerLevel.beginner, .intermediate, .advanced] {
                for gentler in [false, true] {
                    var c = race(level, meters); c.isGentler = gentler
                    let e = stopped(events(c, 14), today: 42, lost: 24)
                    let back = PlanRebuild.rebuilt(e, config: c, from: day(42), catalog: catalog, planId: UUID()).events.filter { $0.date >= day(42) && $0.workout.type != .race }
                    for x in back where x.workout.intervals.count == 1 {
                        XCTAssertEqual(x.workout.intervals[0].target, .heartRateZone(zone: 2), "\(level) \(meters): \(x.workout.title)")
                    }
                    let paced = PaceZoneConverter.applyPaceProgression(to: back, racePace: 330, conversationalPace: 400, speedPace: 315, config: .intermediate,
                                                                       startDate: day(42), endDate: day(97), racePaceEnd: 325, conversationalPaceEnd: 395,
                                                                       speedPaceEnd: 310, raceDistanceMeters: meters)
                    let paces = Set(paced.filter { $0.workout.intervals.count == 1 }.compactMap { e -> Int? in
                        guard case .paceTarget(let b, let r) = e.workout.intervals[0].target else { return nil }
                        return Int(Double(b) * r)
                    })
                    XCTAssertLessThanOrEqual((paces.max() ?? 0) - (paces.min() ?? 0), 5, "\(level) \(meters): easy paces \(paces.sorted())")
                }
            }
        }
    }

    func testKeepingIsANoOp() {
        let c = race(.intermediate, 21097), e = stopped(events(c, 14), today: 42, lost: 3)
        let out = PlanRebuild.rebuilt(e, config: c, from: day(42), catalog: catalog, planId: UUID())
        XCTAssertEqual(out.events.map(\.id), e.map(\.id))
        XCTAssertEqual(out.events.map(\.workout.key), e.map(\.workout.key))
    }

    func testRunningHalfTheWeekOffersFewerDays() {
        let c = race(.intermediate, 21097)
        var e = events(c, 14)
        let byWeek = Dictionary(grouping: e.indices) { cal.dateComponents([.day], from: start, to: e[$0].date).day! / 7 }
        for (week, indices) in byWeek where week < 6 { for (n, i) in indices.sorted(by: { e[$0].date < e[$1].date }).enumerated() { e[i].isCompleted = n % 2 == 1 } }
        let report = PlanRebuild.report(e, config: c, today: day(42))
        XCTAssertEqual(report.advice, .rebuild)
        XCTAssertEqual(report.fewerDays?.count, 3)
        // Two weeks run in full, then a lapse: not a habit.
        var lapse = events(c, 14)
        for i in lapse.indices { lapse[i].isCompleted = lapse[i].date < day(28) || cal.isDate(lapse[i].date, inSameDayAs: day(41)) }
        XCTAssertNil(PlanRebuild.report(lapse, config: c, today: day(42)).fewerDays, "a lapse is not a habit")
        var less = c; less.trainingDays = report.fewerDays!
        let out = PlanRebuild.rebuilt(e, config: less, from: day(42), catalog: catalog, planId: UUID())
        let runs = Dictionary(grouping: out.events.filter { $0.date >= day(42) }) { cal.dateComponents([.day], from: start, to: $0.date).day! / 7 }
        for (week, r) in runs { XCTAssertLessThanOrEqual(r.count, week == 13 ? 4 : 3, "week \(week)") }
    }

    /// Days the runner chose are the days, whatever the advice: easing back too.
    func testChosenDaysHoldWhenEasingBack() {
        let c = race(.intermediate, 21097), e = stopped(events(c, 14), today: 42, lost: 9)
        XCTAssertEqual(PlanRebuild.report(e, config: c, today: day(42)).advice, .easeBack)
        var less = c; less.trainingDays = Array(c.trainingDays.sorted().suffix(3))
        if !less.trainingDays.contains(c.longestWorkoutDay) { less.trainingDays[0] = c.longestWorkoutDay }
        let out = PlanRebuild.rebuilt(e, config: less, from: day(42), catalog: catalog, planId: UUID())
        let used = Set(out.events.filter { $0.date >= day(42) && $0.workout.type != .race }.map { cal.component(.weekday, from: $0.date) - 1 })
        XCTAssertTrue(used.isSubset(of: Set(less.trainingDays)), "\(used.sorted()) vs \(less.trainingDays.sorted())")
    }

    func testEveryRacePlanRebuilds() {
        var all: [(PlanConfiguration, Int, String)] = []
        for (level, n) in [(RunnerLevel.beginner, "b"), (.intermediate, "i"), (.advanced, "a")] {
            for (m, w) in [(5000, 8), (10000, 10), (21097, 14), (42195, 18)] { all.append((race(level, m), w, "\(m) \(n)")) }
        }
        all += [(curve(.beginner15Default), 12, "15K b"), (curve(.advanced15Default), 12, "15K a"), (curve(.intermediate30Default), 16, "30K i"),
                (curve(.advanced50Default), 18, "50K a"), (curve(.competitive21Default), 14, "pro 21"), (curve(.competitive42Default), 18, "pro 42")]
        for (c, weeks, name) in all {
            let usual = events(c, weeks)
            for today in stride(from: 24, to: weeks * 7 - 1, by: 3) {
                for lost in [9, 15, 22, 36, 60] where lost < today {
                    let e = stopped(usual, today: today, lost: lost), tag = "\(name) day \(today) lost \(lost)"
                    let out = PlanRebuild.rebuilt(e, config: c, from: day(today), catalog: catalog, planId: UUID())
                    XCTAssertEqual(out.events.filter { $0.date < day(today) }.map(\.workout.key), e.filter { $0.date < day(today) }.map(\.workout.key), tag)
                    XCTAssertEqual(out.events.filter { $0.workout.type == .race }.map(\.date), usual.filter { $0.workout.type == .race }.map(\.date), tag)
                    XCTAssertEqual(out.events.last?.workout.type, .race, tag)
                    let ahead = out.events.filter { $0.date >= day(today) }
                    XCTAssertLessThanOrEqual(weekly(out.events, from: day(today)).max() ?? 0, Int(Double(weekly(usual, from: start).max()!) * 1.03), "\(tag): never above the plan's peak")
                    XCTAssertEqual(Set(ahead.map { cal.startOfDay(for: $0.date) }).count, ahead.count, "\(tag): a run a day")
                    for x in ahead where x.workout.type != .race {
                        XCTAssertGreaterThanOrEqual(x.workout.minutes, 15, "\(tag) \(x.workout.title)")
                        XCTAssertEqual(Int64(x.workout.intervals.reduce(0) { $0 + $1.duration }.rounded()), x.workout.duration, "\(tag) \(x.workout.title)")
                    }
                    if lost >= 15 {
                        let first = ahead.first { $0.workout.type != .race }
                        if let first, cal.dateComponents([.day], from: first.date, to: usual.last!.date).day! > 7 {
                            XCTAssertNil(first.workout.subtype.isLongRun ? nil : first.workout.subtype.qualityRank, "\(tag): easy first")
                        }
                        XCTAssertLessThanOrEqual(out.longestAfter, usual.map(\.workout.minutes).max()!, tag)
                    }
                }
            }
        }
    }

    /// A plan that keeps its own weeks (Pro, a season, a paced plan): same days, same sessions
    /// later on, only an easier, shorter start.
    func testKeepingTheStructureOnlyEasesTheStart() {
        for c in [race(.intermediate, 21097), curve(.competitive42Default), curve(.advanced15Default)] {
            let usual = events(c, 16), e = stopped(usual, today: 49, lost: 22)
            let out = PlanRebuild.rebuilt(e, config: c, from: day(49), catalog: catalog, planId: UUID(), keepingStructure: true)
            let before = e.filter { $0.date >= day(49) }, after = out.events.filter { $0.date >= day(49) }
            // Same days: a run may go (fewer, not token runs), none is added or moved.
            XCTAssertTrue(Set(after.map(\.date)).isSubset(of: Set(before.map(\.date))), "\(c.distance): same days")
            XCTAssertEqual(out.endDate, cal.startOfDay(for: usual.last!.date))
            for a in after { if let b = before.first(where: { $0.id == a.id }) { XCTAssertLessThanOrEqual(a.workout.duration, b.workout.duration) } }
            XCTAssertLessThan(weekly(out.events, from: day(49)).first!, weekly(e, from: day(49)).first!, "\(c.distance): an easier first week")
            let late = { (x: [WorkoutEvent]) in x.filter { $0.date >= self.day(49 + 42) }.map(\.workout.key) }
            XCTAssertEqual(late(after), late(before), "\(c.distance): the plan's own weeks once back")
        }
    }

    /// The way back climbs from what it gave the week before (15% a week), keeps the plan's own
    /// recovery and taper drops, and has no token runs: fewer runs rather than 15-minute jogs.
    func testTheWayBackClimbsSmoothlyAndKeepsTheTaper() {
        var all: [(PlanConfiguration, Int, String)] = []
        for (level, n) in [(RunnerLevel.intermediate, "i"), (.advanced, "a")] {
            for (m, w) in [(10000, 10), (21097, 14), (42195, 18)] { all.append((race(level, m), w, "\(m) \(n)")) }
        }
        all += [(curve(.competitive42Default), 18, "pro 42"), (curve(.advanced50Default), 18, "50K a")]
        for (c, weeks, name) in all {
            let usual = events(c, weeks)
            for keep in [false, true] {
                for today in stride(from: 35, to: weeks * 7 - 8, by: 7) {
                    for lost in [16, 31, 45] where lost < today {
                        let e = stopped(usual, today: today, lost: lost), tag = "\(name) keep \(keep) day \(today) lost \(lost)"
                        let out = PlanRebuild.rebuilt(e, config: c, from: day(today), catalog: catalog, planId: UUID(), keepingStructure: keep)
                        let ahead = out.events.filter { $0.date >= day(today) && $0.workout.type != .race }
                        let byWeek = Dictionary(grouping: ahead) { cal.dateComponents([.day], from: day(today), to: $0.date).day! / 7 }
                        let total = { (w: Int) in (byWeek[w] ?? []).reduce(0) { $0 + $1.workout.minutes } }
                        let planned = Dictionary(grouping: usual.filter { $0.date >= day(today) && $0.workout.type != .race }) {
                            cal.dateComponents([.day], from: day(today), to: $0.date).day! / 7 }.mapValues { $0.reduce(0) { $0 + $1.workout.minutes } }
                        let last = (byWeek.keys.max() ?? 0)
                        var top = total(0)
                        for w in 1...max(1, last) where byWeek[w] != nil && byWeek[w - 1] != nil {
                            XCTAssertLessThanOrEqual(Double(total(w)), Double(top) * 1.15 + 20, "\(tag) week \(w + 1): \((0...last).map(total))")
                            if keep, let p = planned[w], let q = planned[w - 1], p < q * 9 / 10, total(w - 1) < q {
                                // (Five minutes' slack in tiny weeks: runs come in five-minute steps, at least twenty.)
                                XCTAssertLessThanOrEqual(total(w), total(w - 1) + (total(w - 1) < 90 ? 5 : 0), "\(tag) week \(w + 1) drops in the plan: \((0...last).map(total)) vs \((0...last).map { planned[$0] ?? 0 })")
                            }
                            top = max(top, total(w))
                        }
                        // A new, shorter plan has its own weeks: at least the taper isn't its biggest week.
                        if last >= 3 { XCTAssertLessThan(total(last - 1), (0..<(last - 1)).map(total).max()! + 1, "\(tag): taper \((0...last).map(total))") }
                        for (w, runs) in byWeek where runs.count >= 4 {
                            for r in runs where !r.workout.subtype.isLongRun && r.workout.subtype.qualityRank == nil
                                && (e.first { $0.id == r.id }?.workout.minutes ?? 99) >= 20 {
                                XCTAssertGreaterThanOrEqual(r.workout.minutes, 20, "\(tag) week \(w + 1): \(runs.map(\.workout.minutes))")
                            }
                        }
                    }
                }
            }
        }
    }

    func testPlansWithoutARacePickUpWhereTheyStopped() {
        for (c, weeks, name) in [(PlanConfiguration.couchTo5K, 9, "c25k"), (.walkToRun, 6, "walk"), (.returnToRunning, 4, "return"),
                                 (.vo2maxIntermediate, 8, "vo2"), (.maintenanceBeginner, 12, "maint"), (.shortRunsAdvanced, 12, "short")] {
            let c = curve(c), usual = events(c, weeks)
            let e = stopped(usual, today: 28, lost: 16)
            let out = PlanRebuild.rebuilt(e, config: c, from: day(28), catalog: catalog, planId: UUID())
            let ahead = out.events.filter { $0.date >= day(28) }
            XCTAssertFalse(ahead.isEmpty, name)
            XCTAssertEqual(Set(out.events.map(\.id)).count, out.events.count, name)
            if c.writtenProtocol != nil {
                XCTAssertEqual(ahead.last?.workout.key, usual.last?.workout.key, "\(name): ends on the same run")
                XCTAssertGreaterThan(out.endDate, day(weeks * 7 - 1), "\(name): ends later")
            }
        }
    }

    /// Whatever weekday the race is on, the week before race week keeps its long run, and the
    /// six days before the race have none.
    func testTheLastLongRunIsKept() {
        for (level, meters, weeks) in [(RunnerLevel.beginner, 21097, 14), (.intermediate, 42195, 17), (.advanced, 10000, 11)] {
            for weekday in 0..<7 {
                let c = race(level, meters), raceDay = day(weeks * 7 - 1 - weekday)
                let e = createMarathonPlanV3(startDate: start, raceDate: raceDay, from: catalog, planId: UUID(), config: c)
                func before(_ x: WorkoutEvent) -> Int { cal.dateComponents([.day], from: cal.startOfDay(for: x.date), to: raceDay).day! }
                let long = e.filter { $0.workout.subtype.isLongRun && $0.workout.type != .race }.map(before).min() ?? 99
                XCTAssertTrue((7...12).contains(long), "\(meters), race \(weekday) days before Sunday: last long run \(long) days out")
                XCTAssertGreaterThanOrEqual(e.filter { (1...6).contains(before($0)) }.count, c.trainingDays.count - 2, "\(meters) \(weekday): race week has runs")
            }
        }
    }
}
