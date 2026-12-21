import XCTest
@testable import TrainingPlanKit

/// Plans for a runner with only so much time for a run.
final class RunLimitsTests: XCTestCase {
    private let catalog = loadSampleCatalog()
    private let cal = Calendar.current
    private let start = Calendar.current.date(from: DateComponents(year: 2027, month: 1, day: 4))!   // a Monday
    private let limits = [RunLimits(weekday: 40, weekend: 40), RunLimits(weekday: 40, weekend: 75), RunLimits(weekday: 60, weekend: 60),
                          RunLimits(weekday: 45, weekend: nil), RunLimits(weekday: 30, weekend: 60)]

    private func plan(_ c: PlanConfiguration, weeks: Int, raceDay: Int = 6) -> [WorkoutEvent] {
        createMarathonPlanV3(startDate: start, raceDate: cal.date(byAdding: .day, value: weeks * 7 - 7 + raceDay, to: start)!,
                             from: catalog, planId: UUID(), config: c).sorted { $0.date < $1.date }
    }

    private func most(_ e: WorkoutEvent, _ l: RunLimits) -> Int { l.minutes(onDay: cal.component(.weekday, from: e.date) - 1) ?? 1000 }

    /// Every level and distance that offers limits: the plan with and without them.
    private func each(_ body: (_ limited: [WorkoutEvent], _ full: [WorkoutEvent], RunLimits, PlanConfiguration, String) -> Void) {
        for level in [RunnerLevel.beginner, .intermediate, .advanced] {
            for meters in [5000, 10000, 15000, 21097] {
                var c = PlanConfiguration.raceConfig(level: level, distanceMeters: meters)
                c.planner = .curve
                for weeks in [6, 10, 14, 20] {
                    for raceDay in [6, 2] {
                        c.runLimits = nil
                        let full = plan(c, weeks: weeks, raceDay: raceDay)
                        for l in limits {
                            c.runLimits = l
                            body(plan(c, weeks: weeks, raceDay: raceDay), full, l, c, "\(level) \(meters) \(weeks)w \(l.weekday ?? 0)/\(l.weekend ?? 0)")
                        }
                    }
                }
            }
        }
    }

    func testNoRunIsLongerThanItsDayAllows() {
        each { e, full, l, _, tag in
            XCTAssertEqual(e.map(\.date), full.map(\.date), "\(tag): the same days")
            for x in e where x.workout.type != .race {
                XCTAssertLessThanOrEqual(x.workout.duration, Int64(self.most(x, l)) * 60 , "\(tag): \(x.workout.title) \(x.workout.minutes)")
                XCTAssertGreaterThanOrEqual(x.workout.minutes, 20, "\(tag): \(x.workout.title)")
                XCTAssertEqual(Double(x.workout.duration), x.workout.intervals.reduce(0) { $0 + $1.duration }, accuracy: 1, "\(tag): \(x.workout.title)")
                XCTAssertTrue(x.workout.intervals.allSatisfy { $0.duration > 0 }, "\(tag): \(x.workout.title)")
                XCTAssertTrue(x.workout.key.hasPrefix("p116."), x.workout.key)
            }
        }
    }

    /// Pacing sizes long runs to a distance, and a slow runner's are the longest: not past the limit.
    func testPacingKeepsTheLimits() {
        each { e, _, l, c, tag in
            for value in [28.0, 45, 60] {
                let v = VDOT(value: value), meters = Int(c.distance)
                let race = v.predictedTime(forDistanceMeters: meters)! * 1000 / meters
                let paced = PaceZoneConverter.applyPaceProgression(
                    to: e, racePace: race, conversationalPace: v.easyPaceSecondsPerKm, speedPace: v.fiveKPaceSecondsPerKm,
                    config: .intermediate, startDate: self.start, endDate: e.last!.date, racePaceEnd: race - 5,
                    conversationalPaceEnd: v.easyPaceSecondsPerKm - 5, speedPaceEnd: v.fiveKPaceSecondsPerKm - 5, raceDistanceMeters: meters,
                    isBeginner: c.runnerLevel == .beginner, isAdvanced: c.runnerLevel == .advanced, runLimits: l)
                for x in paced where x.workout.type != .race {
                    XCTAssertLessThanOrEqual(x.workout.duration, Int64(self.most(x, l)) * 60, "\(tag) VDOT \(value): \(x.workout.title)")
                }
            }
        }
    }

    /// Recovery weeks still feel like it, and hard sessions stay in the plan.
    func testTheWeeksKeepTheirShape() {
        each { e, full, _, _, tag in
            func weeks(_ e: [WorkoutEvent]) -> [Int: [WorkoutEvent]] { Dictionary(grouping: e.filter { $0.workout.type != .race }) { $0.planWeekIndex } }
            let now = weeks(e), before = weeks(full)
            func minutes(_ w: [WorkoutEvent]) -> Int { w.reduce(0) { $0 + $1.workout.minutes } }
            for (n, week) in now where n > 0 && week.contains(where: \.isDeloadWeek) {
                guard let last = now[n - 1], last.count == week.count, minutes(before[n]!) < minutes(before[n - 1]!) else { continue }
                XCTAssertLessThan(minutes(week), minutes(last), "\(tag): recovery week \(n + 1)")
            }
            for (a, b) in zip(e, full) {
                XCTAssertLessThanOrEqual(a.workout.trainingLoad, max(b.workout.trainingLoad, Int64(a.workout.minutes * 75)), "\(tag): \(b.workout.title) to \(a.workout.title)")
                if b.workout.isHardDay, !b.workout.subtype.isLongRun { XCTAssertTrue(a.workout.isHardDay, "\(tag): \(b.workout.title) went easy") }
            }
        }
    }

    /// The title says what the session holds.
    func testTitlesMatchTheReps() {
        each { e, _, _, _, tag in
            for x in e where x.workout.type != .race && x.workout.key.contains(".max") {
                let w = x.workout, fast = w.intervals.dropFirst().dropLast().filter { $0.type == .work && ($0.zone ?? 0) >= 3 }.map { Int($0.duration) }
                if w.title.contains(" @ ") {
                    XCTAssertTrue(w.title.contains("(\(fast.reduce(0, +) / 60)min"), "\(tag): \(w.title) \(fast)")
                    XCTAssertLessThanOrEqual(fast.reduce(0, +) * 2, Int(w.duration), "\(tag): \(w.title) is half easy")
                } else if Set(fast).count == 1, w.subtype != .strides, !w.subtype.isLongRun, let first = fast.first {
                    XCTAssertTrue(w.title.contains("\(first / 60)min") || w.title.contains("\(first)s"), "\(tag): \(w.title) \(fast)")
                    if fast.count > 1 { XCTAssertTrue(w.title.contains("(\(fast.count) "), "\(tag): \(w.title) \(fast)") }
                }
            }
        }
    }

    func testOnlyTheOfferingPlansTakeThem() throws {
        let options = PlanOptions(curve: true, runLimits: RunLimits(weekday: 43, weekend: 75))
        XCTAssertEqual(options.runLimits?.weekday, 40, "steps of five")
        XCTAssertEqual(try JSONDecoder().decode(PlanOptions.self, from: JSONEncoder().encode(options)), options)
        XCTAssertNil(try JSONDecoder().decode(PlanOptions.self, from: Data(#"{"intensity":"standard","extendedRecovery":false}"#.utf8)).runLimits, "a plan saved before")
        XCTAssertNotNil(PlanConfiguration.intermediate10Default.with(options).runLimits)
        XCTAssertNil(PlanConfiguration.intermediate42Default.with(options).runLimits)
        XCTAssertNil(PlanConfiguration.competitive10Default.with(options).runLimits)
    }

    func testTheSamePlanEveryTime() {
        var c = PlanConfiguration.raceConfig(level: .intermediate, distanceMeters: 10000)
        c.planner = .curve; c.runLimits = limits[1]
        let a = plan(c, weeks: 12), b = plan(c, weeks: 12)
        XCTAssertEqual(a.map(\.workout.id), b.map(\.workout.id))
        for (_, week) in Dictionary(grouping: a, by: \.planWeekIndex) { XCTAssertEqual(Set(week.map(\.workout.id)).count, week.count) }
    }

    /// What reading the plans showed: the week before race week stays lighter than the fullest one, race
    /// week is only cut where it must be, and an easy run doesn't grow into a second long run.
    func testTheTaperAndTheLongRunStandOut() {
        each { e, full, l, _, tag in
            func weeks(_ e: [WorkoutEvent]) -> [[WorkoutEvent]] {
                Dictionary(grouping: e.filter { $0.workout.type != .race }) { $0.planWeekIndex }.sorted { $0.key < $1.key }.map(\.value)
            }
            let now = weeks(e), before = weeks(full), last = now.count - 2
            func minutes(_ w: [WorkoutEvent]) -> Int { w.reduce(0) { $0 + $1.workout.minutes } }
            let fullest = before[..<last].map(minutes).max()!
            if Double(minutes(before[last])) < Double(fullest) * 0.88, before[last].count == before[last - 1].count {
                XCTAssertLessThan(minutes(now[last]), now[..<last].map(minutes).max()!, "\(tag): no taper")
            }
            for (a, b) in zip(now.last!, before.last!) where b.workout.minutes <= self.most(b, l) {
                XCTAssertEqual(a.workout.minutes, b.workout.minutes, "\(tag): race week")
            }
            for (week, was) in zip(now, before) {
                guard let long = week.first(where: { $0.workout.subtype.isLongRun })?.workout.minutes, long >= 50 else { continue }
                for (a, b) in zip(week, was) where a.workout.subtype == .easy && a.workout.minutes > b.workout.minutes {
                    XCTAssertLessThan(a.workout.minutes, long, "\(tag): easy run grown to the long run")
                }
            }
        }
    }

    /// Three reps a minute shorter beat two whole ones.
    func testASessionKeepsAsMuchWorkAsFits() throws {
        var c = PlanConfiguration.raceConfig(level: .intermediate, distanceMeters: 21097)
        c.planner = .curve
        let full = plan(c, weeks: 12)
        c.runLimits = limits[0]
        let i = try XCTUnwrap(full.firstIndex { $0.workout.title == "Threshold Run (3 x 8min)" })
        XCTAssertEqual(plan(c, weeks: 12)[i].workout.title, "Threshold Run (3 x 7min)")
    }

    /// Less training, less fitness expected from it.
    func testLessTrainingPromisesLess() {
        var c = PlanConfiguration.raceConfig(level: .intermediate, distanceMeters: 21097)
        c.planner = .curve
        let race = cal.date(byAdding: .day, value: 83, to: start)!
        XCTAssertEqual(c.trainingKept(startDate: start, raceDate: race, from: catalog), 1)
        c.runLimits = limits[2]
        let hour = c.trainingKept(startDate: start, raceDate: race, from: catalog)
        c.runLimits = limits[0]
        let forty = c.trainingKept(startDate: start, raceDate: race, from: catalog)
        XCTAssertLessThan(hour, 0.95); XCTAssertLessThan(forty, hour); XCTAssertGreaterThan(forty, 0.5)
        let now = VDOT(value: 42)
        func after(_ kept: Double) -> Double { PlanGain.fitness(after: 12, level: .intermediate, distanceMeters: 21097, current: now, kept: kept).value }
        XCTAssertLessThan(after(forty), after(1)); XCTAssertGreaterThan(after(forty), now.value)
        XCTAssertEqual(after(1), PlanGain.fitness(after: 12, level: .intermediate, distanceMeters: 21097, current: now).value)
    }

    /// Weeks missed, the plan made again: still inside the limits.
    func testTheWayBackKeepsTheLimits() {
        for (meters, l) in [(10000, limits[0]), (21097, limits[1])] {
            for gap in [8, 16, 30] {
                var c = PlanConfiguration.raceConfig(level: .intermediate, distanceMeters: meters)
                c.planner = .curve; c.runLimits = l
                let stopped = cal.date(byAdding: .day, value: 35, to: start)!, today = cal.date(byAdding: .day, value: 35 + gap, to: start)!
                var events = plan(c, weeks: 16)
                for i in events.indices where events[i].date < stopped { events[i].isCompleted = true }
                let out = PlanRebuild.rebuilt(events, config: c, from: today, catalog: catalog, planId: UUID()).events.filter { $0.date >= today }
                XCTAssertGreaterThan(out.count, 10)
                for x in out where x.workout.type != .race {
                    XCTAssertLessThanOrEqual(x.workout.minutes, most(x, l), "\(meters), \(gap) days off: \(x.workout.title)")
                }
            }
        }
    }

    func testNoFinishIsPredictedWithoutLongRuns() {
        func half(_ l: RunLimits?, longDay: Int = 6, meters: Int = 21097) -> PlanConfiguration {
            var c = PlanConfiguration.raceConfig(level: .intermediate, distanceMeters: meters)
            c.planner = .curve; c.runLimits = l; c.longestWorkoutDay = longDay
            return c
        }
        let race = cal.date(byAdding: .day, value: 83, to: start)!
        XCTAssertFalse(half(nil).predictsNoFinish)
        XCTAssertTrue(half(limits[0]).predictsNoFinish)
        XCTAssertFalse(half(limits[1]).predictsNoFinish, "75 minutes at the weekend")
        XCTAssertTrue(half(limits[1], longDay: 3).predictsNoFinish, "the long run is on a Wednesday")
        XCTAssertFalse(half(limits[0], meters: 10000).predictsNoFinish)
        XCTAssertEqual(half(limits[0]).gainsKept(startDate: start, raceDate: race), 0)
        XCTAssertEqual(half(limits[1]).gainsKept(startDate: start, raceDate: race),
                       half(limits[1]).trainingKept(startDate: start, raceDate: race, from: catalog), "the planner needs no catalog")
    }
}
