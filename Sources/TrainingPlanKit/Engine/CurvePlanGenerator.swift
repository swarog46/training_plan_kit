//
//  CurvePlanGenerator.swift
//  TrainingPlanKit
//
//  One planner for every race plan, at any length. A plan is two curves (weekly minutes and
//  the long run) and a fixed week: the long run, one or two hard sessions written here
//  step by step, and easy runs that fill the week up to its minutes.
//

import Foundation

/// Which generator lays a race plan out. Re-pacing a plan regenerates it, so a stored plan
/// must keep the one that made it.
public enum Planner { case classic, curve }

/// The minutes of every week and of its long run.
struct PlanCurve {
    struct Week {
        var minutes: Int
        var longRun: Int
        var isRecovery = false
        /// 1 = the last week before the taper; 0.3 = three tenths of the way there.
        var progress: Double
    }

    /// Where a plan starts and peaks: minutes a week, and minutes of the long run.
    struct Range { let week: (Int, Int), long: (Int, Int) }

    let build: [Week]

    init(config: PlanConfiguration, buildWeeks: Int) {
        let range = Self.range(config)
        let recovery = Self.recoveryWeeks(buildWeeks)
        let climbing = buildWeeks, back = 0.5
        let resumes = recovery.filter { $0 < climbing - 1 }.count
        let small = config.distance < 12500 && (config.runnerLevel == .beginner || config.runnerLevel == .intermediate)
        func round(_ x: Double) -> Int { small ? Int((x / 2).rounded()) * 2 : Self.round5(x) }
        let peaksEarly = (7500..<12500).contains(config.distance) && buildWeeks > 5 && !recovery.contains(buildWeeks - 2)
        let steps = max(1, Double(climbing - recovery.count - (peaksEarly ? 2 : 1)) - back * Double(resumes))
        let start = Double(range.week.0), longStart = Double(range.long.0)
        let peak = min(Double(range.week.1), start * pow(1.075, steps))
        // A marathon needs its long runs whatever the plan's length.
        let longPeak = config.isMarathonClass ? Double(range.long.1) : min(Double(range.long.1), longStart + steps * (config.distance < 7500 ? 3 : config.distance < 12500 ? 5.5 : longStart * 0.13))

        var weeks: [Week] = []
        var up = 0.0
        for index in 0..<max(0, buildWeeks) {
            let progress = Double(index) / Double(max(1, buildWeeks - 1))
            if recovery.contains(index), let before = weeks.last {
                weeks.append(Week(minutes: round(Double(before.minutes) * 0.84),
                                  longRun: round(Double(before.longRun) * (small ? 0.8 : 0.75)),
                                  isRecovery: true, progress: progress))
                up -= back
            } else {
                // The week after a recovery week climbs only part of a step.
                let t = steps == 0 ? 1 : min(1, max(0, up) / steps)
                weeks.append(Week(minutes: round(start + (peak - start) * t),
                                  longRun: round(longStart + (longPeak - longStart) * (config.runnerLevel == .beginner ? pow(t, 1.15) : t)),
                                  progress: progress))
                up += 1
            }
        }
        if peaksEarly, let last = weeks.last {
            weeks[weeks.count - 1].minutes = round(Double(last.minutes) * 0.96)
            weeks[weeks.count - 1].longRun = round(Double(last.longRun) * 0.95)
        }
        build = weeks
    }

    /// Every fourth week is a recovery week, counted back from the taper, so no more than
    /// three building weeks lead into it. The first one comes after three or four weeks.
    static func recoveryWeeks(_ buildWeeks: Int) -> Set<Int> {
        var weeks = stride(from: buildWeeks - 4, through: 1, by: -4).sorted()
        if let first = weeks.first, first < 3 {
            if weeks.count > 1, first == 1 { weeks[0] = 3; weeks[1] = 6 } else { weeks[0] = min(3, buildWeeks - 2) }
        }
        return Set(weeks.filter { $0 > 0 })
    }

    /// The taper, race week included.
    static func taperWeeks(_ config: PlanConfiguration, total: Int) -> Int {
        let long = config.runnerLevel == .beginner ? config.distance >= 12500 && total >= 14 : config.distance >= 20000 && total >= 16
        return config.distance >= 25000 || long ? 3 : 2
    }

    /// Share of the peak week, and of the peak long run, kept in each taper week before race week.
    static func taper(weeksToRace: Int, of length: Int, gentle: Bool) -> (week: Double, long: Double) {
        if gentle { return length == 2 ? (0.74, 0.65) : weeksToRace >= 2 ? (0.75, 0.66) : (0.6, 0.48) }
        return length == 2 ? (0.79, 0.70) : weeksToRace >= 2 ? (0.79, 0.72) : (0.65, 0.52)
    }

    static func round5(_ x: Double) -> Int { Int((x / 5).rounded()) * 5 }

    static func range(_ config: PlanConfiguration) -> Range {
        let base = table(config)
        let scale = config.volumeScale
        // More or fewer days than the plan's own move its minutes, less than in proportion.
        let usual = Double(usualDays(config)), days = Double(config.trainingDays.count)
        let byDays = 0.4 + 0.6 * days / usual
        func w(_ m: Int) -> Int { round5(Double(m) * scale * byDays) }
        func l(_ m: Int) -> Int { max(min(m, 60), round5(Double(m) * min(1, scale + 0.05))) }
        var week = (w(base.week.0), w(base.week.1)), long = (l(base.long.0), l(base.long.1))
        if let carried = config.carried {
            // The season goes on from there, and a later block peaks above a first one.
            let marathon = config.isMarathonClass ? 1.06 : 1
            week.1 = max(round5(Double(week.1) * marathon), round5(Double(carried.week) * 1.12))
            long.1 = max(long.1, round5(Double(carried.longRun) * 1.1))
            week.0 = max(week.0, min(carried.week, round5(Double(week.1) * 0.9)))
            long.0 = max(long.0, min(carried.longRun, round5(Double(long.1) * 0.9)))
        }
        return Range(week: week, long: long)
    }

    static func usualDays(_ c: PlanConfiguration) -> Int {
        let column = c.distance < 7500 ? 0 : c.distance < 12500 ? 1 : c.distance < 25000 ? 2 : 3
        switch c.runnerLevel {
        case .beginner: return [2, 2, 3, 4][column]
        case .intermediate: return [3, 3, 4, 4][column]
        case .advanced: return [4, 4, 5, 5][column]
        case .competitive: return [5, 5, 6, 6][column]
        }
    }

    private static func table(_ c: PlanConfiguration) -> Range {
        let column: Int
        switch c.distance {
        case ..<7500: column = 0       // 5K
        case ..<12500: column = 1      // 10K
        case ..<18000: column = 2      // 15K, 10 mile
        case ..<25000: column = 3      // half
        case ..<35000: column = 4      // 30K
        case ..<44000: column = 5      // marathon
        default: column = 6            // 50K
        }
        let rows: [Range]
        switch c.runnerLevel {
        case .beginner:
            rows = [Range(week: (70, 86), long: (41, 49)),
                    Range(week: (90, 114), long: (60, 72)),
                    Range(week: (115, 180), long: (60, 100)),
                    Range(week: (120, 208), long: (60, 115)),
                    Range(week: (150, 270), long: (65, 155)),
                    Range(week: (170, 310), long: (70, 180)),
                    Range(week: (170, 340), long: (70, 200))]
        case .intermediate:
            rows = [Range(week: (108, 130), long: (46, 58)),
                    Range(week: (156, 195), long: (60, 80)),
                    Range(week: (220, 275), long: (85, 105)),
                    Range(week: (210, 278), long: (85, 116)),
                    Range(week: (235, 330), long: (85, 150)),
                    Range(week: (240, 345), long: (90, 175)),
                    Range(week: (240, 385), long: (85, 210))]
        case .advanced:
            rows = [Range(week: (210, 240), long: (70, 80)),
                    Range(week: (210, 256), long: (70, 86)),
                    Range(week: (228, 305), long: (70, 95)),
                    Range(week: (238, 330), long: (80, 115)),
                    Range(week: (255, 355), long: (90, 145)),
                    Range(week: (255, 375), long: (90, 160)),
                    Range(week: (255, 410), long: (90, 200))]
        case .competitive:
            rows = [Range(week: (180, 250), long: (50, 70)),
                    Range(week: (250, 340), long: (70, 100)),
                    Range(week: (300, 400), long: (80, 110)),
                    Range(week: (330, 395), long: (90, 115)),
                    Range(week: (380, 480), long: (100, 150)),
                    Range(week: (385, 500), long: (110, 155)),
                    Range(week: (400, 540), long: (100, 200))]
        }
        return rows[column]
    }
}

/// The planner behind RunPlan's race plans from 1.16. The week's minutes and long run come
/// from `PlanCurve`; every session is written here as warm-up, reps and cool-down, and its
/// reps grow with the plan. The same plan comes out for the same configuration and length,
/// so re-pacing or rebuilding a plan lands on the same sessions.
final class CurvePlanGenerator: PlanGeneratorV3 {
    private typealias Session = (type: String, workout: Workout)
    private enum Pace { case warm, cool, easy, jog, steady, threshold, fiveK, goal, hill, stride }
    private struct Step { var seconds: Double; var pace: Pace }
    private enum Kind { case hills, tempo, intervals, racePace, progression, strides }

    /// A plan shorter than its phases' minimum is generated whole and loses its first weeks;
    /// the curve is drawn over the weeks the runner gets.
    private lazy var shownWeeks = actualWeeksToGenerate - weeksToTrim
    private lazy var taperLength = PlanCurve.taperWeeks(config, total: shownWeeks)
    private lazy var shownBuild = max(1, shownWeeks - taperLength)

    private lazy var curve = PlanCurve(config: config, buildWeeks: shownBuild)
    private lazy var days = config.trainingDays.count
    private lazy var upWeeks = curve.build.indices.filter { !curve.build[$0].isRecovery }
    /// 0 beginner … 3 competitive.
    private lazy var level: Int = {
        switch config.runnerLevel { case .beginner: 0; case .intermediate: 1; case .advanced: 2; case .competitive: 3 }
    }()
    /// The hard sessions of each building week, worked out once for the whole plan.
    private lazy var schedule: [Int: Plan] = {
        Dictionary(uniqueKeysWithValues: upWeeks.enumerated().map { ($1, plan(done: $0, left: upWeeks.count - 1 - $0)) })
    }()
    private struct Plan { var kinds: [Kind]; var raceLong = false }
    private var budget: Int?

    /// The weeks written out for this level and distance, where there are some.
    private lazy var rows: [PlanRow]? = cycle ?? PlanRow.plan(config, weeks: shownWeeks)
    /// A plan without a race: its weeks, gone round as long as it runs.
    private lazy var cycle: [PlanRow]? = PlanRow.cycle(config).map { rows in (0..<max(1, actualWeeksToGenerate)).map { rows[$0 % rows.count] } }

    override var ownRecoveryWeeks: Set<Int>? {
        let weeks = rows.map { rows in Set(rows.indices.filter { rows[$0].recovery }) } ?? PlanCurve.recoveryWeeks(shownBuild)
        return Set(weeks.map { $0 + weeksToTrim })
    }

    override func buildWeek(week generated: Int) {
        let week = max(0, generated - weeksToTrim)   // dropped weeks are never shown
        if let cycle {
            workoutsByWeek[generated] = distinct(written(cycle[min(week, cycle.count - 1)], progress: 1))
        } else if generated == actualWeeksToGenerate - 1 {
            workoutsByWeek[generated] = distinct(raceWeek())
        } else if let rows, week < rows.count {
            workoutsByWeek[generated] = distinct(written(rows[week], progress: Double(week) / Double(max(1, rows.count))))
        } else if week < shownBuild {
            workoutsByWeek[generated] = distinct(trainingWeek(curve.build[week], week: week))
        } else if let peak = curve.build.max(by: { $0.minutes < $1.minutes }) {
            let share = PlanCurve.taper(weeksToRace: actualWeeksToGenerate - 1 - generated, of: taperLength, gentle: level == 0)
            var target = peak
            target.minutes = PlanCurve.round5(Double(peak.minutes) * share.week)
            target.longRun = max(min(peak.longRun, 35), PlanCurve.round5(Double(peak.longRun) * share.long))
            workoutsByWeek[generated] = distinct(trainingWeek(target, week: week, taper: true))
        }
    }

    // MARK: - A week

    private func trainingWeek(_ target: PlanCurve.Week, week: Int, taper: Bool = false) -> [Session] {
        let easing = taper || target.isRecovery
        let long = longRun(target, week: week, taper: taper)
        var sessions: [Session] = [("long", long)]
        var slots = days - 1
        guard slots > 0 else { return sessions }
        let kinds: [Kind]
        if let plan = schedule[week], !easing {
            kinds = plan.kinds
        } else if target.isRecovery {
            // Threshold and short reps take turns; advanced 5K and 10K plans start with the reps.
            let first: Kind = .tempo
            kinds = level == 0 ? (days <= 2 ? [] : [.strides]) : [!config.isLongRaceClass || recoveryCount(before: week) % 2 == 0 ? first : .intervals]
        } else if startsTaper(week), config.isMarathonClass, level > 0 {
            kinds = [.tempo]
        } else if startsTaper(week) {
            kinds = level >= 2 && !(config.isLongRaceClass && config.distance < 25000) ? [.racePace, config.distance < 7500 ? .tempo : .intervals] : [.racePace]
        } else {
            kinds = level >= 2 && slots >= 4 && !config.isMarathonClass ? [.racePace, .tempo] : [.racePace]
        }
        // With two runs a week the second one is whatever the week has left.
        budget = slots == 1 ? target.minutes - long.minutes : nil
        var hadStrides = false
        let hardless = kinds.isEmpty && !target.isRecovery
        for kind in kinds.prefix(slots) {
            let workout = quality(kind, week: week, progress: target.progress, easing: easing)
            sessions.append((Self.slot(workout.subtype), workout))
            if workout.subtype == .strides { hadStrides = true }
            slots -= 1
        }

        // Easy runs take the minutes that are left; one of them ends with strides.
        guard slots > 0 else {
            let over = sessions.reduce(0) { $0 + $1.workout.minutes } - target.minutes
            if over > 0, sessions.count == 2 { sessions[1].workout = shortened(sessions[1].workout, by: over) }
            return sessions
        }
        var left = target.minutes - sessions.reduce(0) { $0 + $1.workout.minutes }
        // A week too small for its easy runs takes the minutes from the hard sessions' warm-ups.
        for index in sessions.indices.dropFirst() where left < slots * minEasy {
            let before = sessions[index].workout.minutes
            sessions[index].workout = shortened(sessions[index].workout, by: slots * minEasy - left)
            left += before - sessions[index].workout.minutes
        }
        let longest = min(long.minutes - 10, level == 3 ? 100 : 80)
        var lengths = easyLengths(left, runs: slots, longest: max(minEasy, longest),
                                  mediumLong: config.isMarathonClass && level >= 1 && !easing)
        // A beginner's hard week keeps its other runs plain.
        if !hadStrides, !target.isRecovery || level == 0, level > 0 || hardless, let shortest = lengths.indices.last, slots > 1 || level != 1 || days <= 3 {
            let minutes = min(lengths.remove(at: shortest), 50)
            sessions.append(("easy_strides", strides(minutes: minutes, reps: level == 0 ? 4 : target.progress < 0.5 ? 6 : 8)))
        }
        for minutes in lengths { sessions.append(("easy", easy(minutes))) }
        return sessions
    }

    private var minEasy: Int { level == 0 ? 25 : 30 }

    /// Runs of different lengths (so no two are the same run), longest first.
    private func easyLengths(_ minutes: Int, runs: Int, longest: Int, mediumLong: Bool, least: Int? = nil) -> [Int] {
        let minEasy = least ?? self.minEasy
        var left = minutes, out: [Int] = []
        for n in 0..<runs {
            let even = Double(left) / Double(runs - n)
            // Marathon weeks carry a second longish run.
            let tilt = n == 0 && runs > 1 ? (mediumLong ? 1.25 : 1.15) : 1
            let length = max(minEasy, min(longest, PlanCurve.round5(even * tilt)))
            out.append(length)
            left -= length
        }
        return out.sorted(by: >)
    }

    /// A written-out week: its long run, its hard sessions, strides, and easy runs for the rest.
    private func written(_ row: PlanRow, progress: Double) -> [Session] {
        var sessions: [Session] = [("long", row.longFast.map { raceLong(row.long, $0.reps, $0.minutes) } ?? plainLong(row.long))]
        for session in row.hard.prefix(days - 1) {
            let rung = (session.reps, session.minutes), workout: Workout
            switch session.kind {
            case .hills: workout = hills((session.reps, session.minutes * 60))
            case .intervals: workout = intervals(rung)
            case .fartlek:
                workout = make(.intervals, .intervalRun, "Fartlek (\(session.reps) x \(Int(session.minutes))min)",
                               reps(session.reps, session.minutes * 60, .fiveK, jog: session.minutes * 60))
            case .pyramid: workout = pyramid(Int(session.minutes))
            case .combo: workout = combo(rung)
            case .trial:
                workout = make(.timeTrial, .thresholdRun, "Time Trial (\(Int(session.minutes))min)", reps(1, session.minutes * 60, .threshold, jog: 0))
            case .racePace: workout = racePace(rung)
            case .threshold:
                workout = session.reps == 1
                    ? make(.threshold, .thresholdRun, "Threshold Run (\(Int(session.minutes))min)", reps(1, session.minutes * 60, .threshold, jog: 0))
                    : tempo(rung)
            }
            sessions.append((Self.slot(workout.subtype), workout))
        }
        let runs = days - sessions.count
        guard runs > 0 else { return sessions }
        let least = level == 0 ? 20 : 30
        // More or fewer days than the plan's own keep its sessions and change its easy running.
        let left = PlanRow.minutes(row, config) - sessions.reduce(0) { $0 + $1.workout.minutes }
        var lengths = easyLengths(max(left, runs * least), runs: runs, longest: max(least, min(row.long, 100)),
                                  mediumLong: config.isMarathonClass && level >= 1 && !row.recovery, least: least)
        let minutes = min(lengths.removeLast(), 50)
        sessions.append(level == 0 && !row.hard.isEmpty && row.recovery
            ? ("easy", easy(minutes)) : ("easy_strides", strides(minutes: minutes, reps: level == 0 ? 4 : progress < 0.5 ? 6 : 8)))
        for minutes in lengths { sessions.append(("easy", easy(minutes))) }
        return sessions
    }

    private func plainLong(_ minutes: Int) -> Workout {
        config.isShortRuns ? easy(minutes)
            : make(.steadyLong, .longRun, "Long Run", [Step(seconds: Double(minutes * 60), pace: .easy)], roundUp: false)
    }

    /// A long run with race-pace blocks near its end.
    private func raceLong(_ length: Int, _ n: Int, _ minutes: Double) -> Workout {
        let float: Double = config.isMarathonClass && minutes >= 10 ? (rows != nil ? 3 : 5) : minutes >= 8 ? 3 : 2
        let lead = Double(length - 10) - Double(n) * minutes - Double(n - 1) * float
        guard lead >= 10 else { return plainLong(length) }
        var steps = [Step(seconds: lead * 60, pace: .easy)]
        for block in 0..<n {
            if block > 0 { steps.append(Step(seconds: float * 60, pace: .easy)) }
            steps.append(Step(seconds: minutes * 60, pace: .goal))
        }
        steps.append(Step(seconds: 600, pace: .easy))
        let work = Int(Double(n) * minutes)
        let (subtype, name): (WorkoutSubtype, String) = config.isMarathonClass ? (.raceRehearsalM, "MP")
            : config.isLongRaceClass ? (.raceRehearsalHM, "HMP") : (.raceRehearsal10K, "10KP")
        guard config.distance >= 7500, isSubtypeEligible(subtype) else {
            return make(.progressiveLong, .longRun, "Progressive Long Run", steps, roundUp: false)
        }
        return make(subtype, .longRun, "Race Rehearsal (\(work)min @ \(name))", steps, roundUp: false)
    }

    // MARK: - Which hard sessions

    /// The hard sessions of one building week, counted back from the last one, so a plan of
    /// any length ends the same way. The first weeks build strength and threshold; the later
    /// ones alternate race pace in the long run with race pace midweek and an easy long run.
    private func plan(done: Int, left: Int) -> Plan {
        let total = done + left + 1
        let short = config.distance < 7500, middle = !short && !config.isLongRaceClass
        let specific = level == 1 && short ? left < max(1, total - 2)
            : Double(left) < (Double(total) * (config.carried != nil ? 0.8 : short ? 0.55 : 0.65)).rounded(.up)
        let even = left % 2 == 0
        switch level {
        case 0:
            // Easy weeks, then threshold, then the race's own pace.
            if short {
                if left < (total >= 5 ? 2 : 1) { return Plan(kinds: [.racePace]) }
                return Plan(kinds: [Double(done) < Double(total) * 0.4 ? .strides : .tempo])
            }
            if done < 2 && left > 0 { return Plan(kinds: [.strides]) }
            if left == 0 { return Plan(kinds: [config.isMarathonClass ? .strides : .racePace]) }
            if middle { return Plan(kinds: [left < 2 && total >= 5 ? .racePace : done == 2 && total >= 6 ? .hills : .tempo]) }
            let raceLongs = config.isMarathonClass ? [2, 4, 6] : [1, 4]
            if raceLongs.contains(left), done >= total / 2 { return Plan(kinds: [.strides], raceLong: true) }
            if total >= 6, done == 2 || done == 4 && config.isLongRaceClass && total >= 9 { return Plan(kinds: [.hills]) }
            if config.isLongRaceClass, left == (config.isMarathonClass ? 3 : 2), total >= 6 { return Plan(kinds: [.racePace]) }
            return Plan(kinds: [.tempo])
        case 1:
            if !specific || middle && left >= 4 && done < 2 {
                if config.isLongRaceClass, done % 4 == 2 { return Plan(kinds: [.intervals]) }
                return Plan(kinds: [done % 2 == 0 ? .hills : .tempo])
            }
            // Race pace takes turns with threshold.
            if short, left == 1, total >= 5 { return Plan(kinds: [.racePace], raceLong: true) }
            if short { return Plan(kinds: [left % 2 == 1 && total >= 6 || total == 5 && left == 3 ? .tempo : .racePace]) }
            if middle {
                // Race pace, 5K effort and threshold take turns; threshold weeks carry race pace in the long run.
                if left == 0 { return Plan(kinds: [.racePace]) }
                if left == 1 { return Plan(kinds: [.intervals], raceLong: true) }
                return Plan(kinds: [left % 2 == 0 ? .tempo : .intervals], raceLong: left == 4 && total >= 8)
            }
            if even { return Plan(kinds: [.tempo], raceLong: true) }
            if config.distance < 18000 { return Plan(kinds: [.racePace, .intervals]) }
            return Plan(kinds: [left % 4 == 1 ? .racePace : .intervals])
        default:
            if done == 0, total > 5, config.isLongRaceClass { return Plan(kinds: [.hills]) }
            if !specific { return Plan(kinds: [(config.isMarathonClass ? done % 3 == 2 : done % 2 == 1) ? .intervals : .hills, .tempo]) }
            if short { return Plan(kinds: [.racePace, .tempo]) }
            if middle {
                if left == 0 || left == 3 && total >= 6 { return Plan(kinds: [.intervals], raceLong: true) }
                return Plan(kinds: [left % 3 == 1 ? .racePace : .intervals, .tempo])
            }
            if even { return Plan(kinds: [.tempo], raceLong: true) }
            guard config.isMarathonClass else { return Plan(kinds: [.intervals, .racePace]) }
            return Plan(kinds: [config.distance > 44000 ? .hills : .intervals, .racePace])
        }
    }

    private func weeksToRace(_ week: Int) -> Int { shownWeeks - 1 - week }
    /// The first taper week still trains; the ones after it only remind.
    private func startsTaper(_ week: Int) -> Bool { weeksToRace(week) == taperLength - 1 }

    private func recoveryCount(before week: Int) -> Int {
        curve.build.indices.filter { $0 < week && curve.build[$0].isRecovery }.count
    }

    // MARK: - Ladders

    /// The rung of a ladder for this week: its uses through the plan are spread evenly from the
    /// bottom to the top, so a session only ever grows and is biggest the last time. Few uses
    /// climb at most two rungs at a time.
    private func rung(_ range: ClosedRange<Int>, week: Int, easing: Bool, uses: (Plan) -> Bool) -> Int {
        if easing { return range.lowerBound }
        let weeks = upWeeks.filter { schedule[$0].map(uses) ?? false }
        guard let index = weeks.firstIndex(of: week) else { return range.lowerBound }
        guard weeks.count > 1 else { return min(range.lowerBound + (level == 0 ? 0 : 1), range.upperBound) }
        let top = min(range.upperBound, range.lowerBound + (level == 0 ? 1 : 2) * (weeks.count - 1) + (level == 0 ? 0 : 1))
        let share = Double(index) / Double(weeks.count - 1)
        return range.lowerBound + Int((Double(top - range.lowerBound) * share).rounded())
    }

    private func quality(_ kind: Kind, week: Int, progress: Double, easing: Bool) -> Workout {
        func pick<T>(_ ladder: [T]) -> T {
            ladder[rung(0...(ladder.count - 1), week: week, easing: easing) { $0.kinds.contains(kind) }]
        }
        switch kind {
        case .strides: return strides(minutes: budget.map { max(20, min(40, $0)) } ?? (level == 0 ? 30 : 40), reps: level == 0 ? 4 : 6)
        case .progression: return progression(progress: progress)
        case .hills: return hills(pick([[(6, 30), (6, 45), (8, 45)], [(8, 45), (8, 60), (10, 60)],
                                        [(8, 60), (10, 60), (8, 75), (8, 90)], [(10, 60), (8, 75), (8, 90), (10, 90)]][level]))
        case .tempo:
            if easing {
                let minutes = [12, 20, 20, 25][level] - (config.distance < 7500 ? (level == 1 ? 8 : 3) : 0)
                return make(.threshold, .thresholdRun, "Threshold Run (\(minutes)min)", reps(1, Double(minutes) * 60, .threshold, jog: 0))
            }
            let ladders: [[(Int, Double)]] = [[(3, 4), (3, 5), (3, 6), (2, 10), (3, 7)],
                                              [(3, 6), (3, 7), (3, 8), (2, 13), (3, 9), (3, 10), (4, 8), (2, 17), (3, 12), (2, 19)],
                                              config.isLongRaceClass ? [(3, 6), (3, 7), (3, 8), (3, 9), (3, 10), (4, 8), (2, 17), (3, 12)] : [(3, 8), (4, 6), (3, 9), (4, 7), (3, 10)],
                                              [(3, 8), (4, 7), (3, 10), (4, 8), (2, 17), (3, 12), (4, 9), (2, 20), (5, 8)]]
            var ladder = ladders[level]
            // Shorter races need less of it.
            if !config.isLongRaceClass { ladder = Array(ladder.filter { level != 1 || $0 != (2, 13) }.prefix(level == 0 ? 3 : level == 1 ? (config.distance < 7500 ? 3 : 6) : 5)) }
            // Marathon weeks with race pace in the long run keep it moderate.
            if config.isMarathonClass, level > 0 { ladder = Array(ladder.prefix(level == 1 ? 10 : 9).dropFirst(level == 1 ? 1 : 2)) }
            if level == 1, config.distance < 25000, config.isLongRaceClass { ladder = Array(ladder.prefix(8)) }
            return tempo(pick(ladder))
        case .intervals:
            if easing { return intervals(weeksToRace(week) < taperLength ? (5, 2) : (8, 1)) }
            let ladders: [[(Int, Double)]] = [[(5, 1), (6, 1), (5, 2)], config.isLongRaceClass ? [(6, 2), (5, 3), (6, 3), (5, 4)] : [(5, 3), (6, 3), (5, 4), (5, 4)],
                                              [(5, 3), (8, 2), (6, 3), (5, 4), (7, 3), (6, 4)], [(6, 3), (5, 4), (7, 3), (6, 4), (5, 5)]]
            // Long races keep them shorter than the race-pace work.
            return intervals(pick(config.distance >= 7500 && (config.isLongRaceClass || level >= 2) && level > 0 ? Array(ladders[level].dropLast()) : ladders[level]))
        case .racePace:
            if config.isMarathonClass {
                let ladder: [Double] = [[20, 25, 30, 35], [20, 25, 30, 40, 45], [25, 30, 35, 40], [30, 35, 40, 45]][level]
                return racePace(easing ? (1, level == 0 ? 15 : 20) : (1, pick(ladder)))
            }
            let ladder: [(Int, Double)]
            if config.isLongRaceClass {
                ladder = [[(3, 6), (2, 10), (3, 8)], [(2, 10), (3, 8), (2, 15), (3, 12), (2, 18)],
                          [(3, 8), (3, 10), (2, 16), (3, 12), (2, 20)], [(3, 10), (3, 12), (2, 20), (3, 14)]][level]
                if easing { return racePace(!startsTaper(week) ? (3, level == 0 ? 4 : 5) : [(2, 8), (2, 12), (3, 10), (3, 10)][level]) }
            } else if config.distance >= 7500 {
                ladder = [[(3, 4), (3, 5), (2, 8)], [(4, 6), (3, 10)],
                          [(5, 4), (5, 5), (4, 7), (3, 10)], [(5, 5), (4, 7), (3, 10), (4, 8)]][level]
                if easing { return racePace(!startsTaper(week) ? (3, 4) : [(3, 4), (4, 5), (5, 4), (5, 4)][level]) }
            } else {
                ladder = [[(3, 3), (3, 4), (4, 4)], [(6, 2), (5, 3), (4, 4)],
                          [(8, 2), (5, 3), (6, 3), (5, 4)], [(6, 3), (7, 3), (5, 4), (6, 4)]][level]
                if easing { return racePace([(3, 3), (4, 3), (5, 3), (5, 3)][level]) }
            }
            return racePace(pick(ladder))
        }
    }

    /// A 5K plan's weeks are small: its sessions warm up less, to leave the long run its minutes.
    private var small: Bool { rows != nil && config.distance > 0 && config.distance < 7500 }
    private var warm: Double { (small ? [8, 10, 15, 15] : [10, 12, 15, 15])[level] * 60 }
    private var cool: Double { (small ? [5, 7, 10, 10] : [8, 10, 10, 10])[level] * 60 }

    private func hills(_ rung: (Int, Double)) -> Workout {
        let (n, work) = rung
        return make(.hillRepeats, .intervalRun, "Hill Repeats (\(n) x \(Int(work))s)", reps(n, work, .hill, jog: rows != nil || work > 60 ? 120 : 90))
    }

    private func tempo(_ rung: (Int, Double)) -> Workout {
        let (n, minutes) = rung
        return make(.threshold, .thresholdRun, "Threshold Run (\(n) x \(Int(minutes))min)", reps(n, minutes * 60, .threshold, jog: minutes > 10 ? 180 : 120))
    }

    /// Reps at 5K effort.
    private func intervals(_ rung: (Int, Double)) -> Workout {
        let (n, minutes) = rung
        return make(.intervals, .intervalRun, "Intervals (\(n) x \(Int(minutes))min)", reps(n, minutes * 60, .fiveK, jog: rows == nil ? (minutes > 2 ? 120 : 90) : minutes <= 1 ? 75 : minutes >= 4 ? 150 : 120))
    }

    /// A minute, two, up to the longest, and back down, jogging between.
    private func pyramid(_ top: Int) -> Workout {
        let runs = Array(1...max(1, top)) + (1..<max(1, top)).reversed()
        var steps = [Step(seconds: warm, pace: .warm)]
        for (n, minutes) in runs.enumerated() {
            if n > 0 { steps.append(Step(seconds: runs[n - 1] > 2 ? 120 : 90, pace: .jog)) }
            steps.append(Step(seconds: Double(minutes * 60), pace: .fiveK))
        }
        return make(isSubtypeEligible(.ladderIntervals) ? .ladderIntervals : .intervals, .intervalRun,
                    "Pyramid (\(runs.map(String.init).joined(separator: "-")) min)", steps + [Step(seconds: cool, pace: .cool)])
    }

    /// Threshold reps, then four quicker minutes on tired legs.
    private func combo(_ rung: (Int, Double)) -> Workout {
        let (n, minutes) = rung
        var steps = reps(n, minutes * 60, .threshold, jog: minutes > 10 ? 180 : 120)
        let end = steps.removeLast()
        for rep in 0..<4 { steps += [Step(seconds: rep == 0 ? 180 : 60, pace: .jog), Step(seconds: 60, pace: .fiveK)] }
        return make(.threshold, .thresholdRun, "Threshold + Speed (\(n) x \(Int(minutes))min + 4 x 1min)", steps + [end])
    }

    private func progression(progress: Double) -> Workout {
        let fast = Double([8, 10, 12, 15][level]) * 60, steady = Double(progress < 0.5 ? 10 : 15) * 60
        let total = Double(budget.map { max(30, min(45, $0)) } ?? (config.isLongRaceClass ? 45 : 40)) * 60
        // Up to the 10K the middle stays easy: there "steady" would already be race pace.
        let middle: Pace = config.isLongRaceClass ? .steady : .easy
        let finish: Pace = config.isLongRaceClass ? .threshold : .steady
        return make(.progression, .progressionRun, "Progression Run",
                    [Step(seconds: total - steady - fast, pace: .easy), Step(seconds: steady, pace: middle), Step(seconds: fast, pace: finish)])
    }

    /// The race's own pace: reps up to the 10K, blocks from the 15K up.
    private func racePace(_ rung: (Int, Double)) -> Workout {
        let (n, minutes) = rung
        let blocks = reps(n, minutes * 60, .goal, jog: minutes >= (rows != nil ? 12 : 10) ? 180 : 120)
        if config.isMarathonClass {
            let title = n == 1 ? "Marathon Pace (\(Int(minutes))min)" : "Marathon Pace (\(n) x \(Int(minutes))min)"
            return isSubtypeEligible(.marathonPace) ? make(.marathonPace, .thresholdRun, title, blocks)
                : tempo(minutes >= 30 ? (3, 10) : minutes >= 20 ? (3, 7) : (3, 5))
        }
        if config.isLongRaceClass {
            return make(.tempo, .thresholdRun, "Tempo Run (\(n) x \(Int(minutes))min)", blocks)
        }
        if config.distance >= 7500 {
            return isSubtypeEligible(.tenkPace)
                ? make(.tenkPace, .thresholdRun, "10K Pace (\(n) × \(Int(minutes * 60))s)", blocks)
                : make(.threshold, .thresholdRun, "Threshold Run (\(n) x \(Int(minutes))min)", blocks)
        }
        return isSubtypeEligible(.fivekPace)
            ? make(.fivekPace, .intervalRun, "5K Pace (\(n) × \(Int(minutes * 60))s)", blocks)
            : make(.intervals, .intervalRun, "Intervals (\(n) x \(Int(minutes))min)", blocks)
    }

    private func strides(minutes: Int, reps count: Int) -> Workout {
        var steps = [Step(seconds: Double(minutes * 60 - count * 80 - 220), pace: .easy)]
        for _ in 0..<count { steps += [Step(seconds: 20, pace: .stride), Step(seconds: 60, pace: .jog)] }
        steps[steps.count - 1] = Step(seconds: 280, pace: .easy)
        return make(.strides, .easyRun, "Easy + Strides (\(count) x 20s)", steps, roundUp: false)
    }

    private func easy(_ minutes: Int) -> Workout {
        minutes >= 80
            ? make(.mediumLong, .longRun, "Medium-Long Run", [Step(seconds: Double(minutes * 60), pace: .easy)], roundUp: false)
            : make(.easy, .easyRun, "Easy Run", [Step(seconds: Double(minutes * 60), pace: .easy)], roundUp: false)
    }

    // MARK: - The long run

    private func longRun(_ target: PlanCurve.Week, week: Int, taper: Bool) -> Workout {
        let plain = make(.steadyLong, .longRun, "Long Run", [Step(seconds: Double(target.longRun * 60), pace: .easy)], roundUp: false)
        // The marathon's first taper week still has a little race pace in its long run.
        let farTaper = taper && config.isMarathonClass && level > 0 && startsTaper(week)
        guard farTaper || (!taper && !target.isRecovery && schedule[week]?.raceLong == true) else { return plain }
        return racePaceLong(target, week: week) ?? plain
    }

    /// A long run with the race's pace in it: easy first, blocks at goal pace with easy
    /// minutes between, 10 easy to finish.
    private func racePaceLong(_ target: PlanCurve.Week, week: Int) -> Workout? {
        let ladder: [(Int, Int)]
        let subtype: WorkoutSubtype, name: String
        var length = target.longRun, float = 5
        if config.distance < 7500 {
            // A 5K plan's faster long run ends with ten minutes at threshold.
            let lead = target.longRun - 15
            guard lead >= 30 else { return nil }
            return make(.progressiveLong, .longRun, "Progressive Long Run", [Step(seconds: Double(lead * 60), pace: .easy),
                        Step(seconds: 600, pace: .threshold), Step(seconds: 300, pace: .easy)], roundUp: false)
        } else if config.isMarathonClass {
            ladder = [[(1, 20), (1, 25), (2, 15)], [(1, 25), (2, 15), (2, 20), (2, 25), (3, 20), (2, 30)],
                      [(1, 30), (2, 20), (2, 25), (3, 20), (3, 25), (1, 75)], [(1, 30), (2, 20), (1, 50), (3, 20), (3, 25), (1, 75)]][level]
            (subtype, name) = (.raceRehearsalM, "MP")
            length = PlanCurve.round5(Double(length) * (level == 0 ? 0.95 : 0.91))
        } else if config.isLongRaceClass {
            let long: [[(Int, Int)]] = [[(1, 15), (1, 20), (2, 12)], [(1, 20), (2, 12), (2, 15), (1, 30), (2, 20)],
                                        [(2, 12), (3, 10), (3, 12), (2, 20), (3, 15), (3, 15)], [(3, 10), (3, 12), (3, 15), (2, 25)]]
            ladder = config.distance < 20000 && level > 0 ? Array(long[level].dropLast()) : long[level]
            (subtype, name) = (.raceRehearsalHM, "HMP")
            float = 3
        } else {
            ladder = [[(2, 8)], [(2, 5), (2, 6), (3, 5), (3, 6)], [(3, 5), (3, 6), (4, 6)], [(3, 6), (4, 6)]][level]
            (subtype, name) = (.raceRehearsal10K, "10KP")
            float = 2
        }
        let top = rung(0...(ladder.count - 1), week: week, easing: schedule[week] == nil) { $0.raceLong }
        for index in stride(from: top, through: 0, by: -1) {
            let (n, minutes) = ladder[index]
            let lead = length - n * minutes - (n - 1) * float - 10
            guard lead >= 25 else { continue }
            let eligible = isSubtypeEligible(subtype)
            // Without the race-pace sessions the fast part is steady running.
            let pace: Pace = eligible ? .goal : .steady
            var steps = [Step(seconds: Double(lead * 60), pace: .easy)]
            for block in 0..<n {
                if block > 0 { steps.append(Step(seconds: Double(float * 60), pace: .easy)) }
                steps.append(Step(seconds: Double(minutes * 60), pace: pace))
            }
            steps.append(Step(seconds: 600, pace: .easy))
            return eligible
                ? make(subtype, .longRun, "Race Rehearsal (\(n * minutes)min @ \(name))", steps, roundUp: false)
                : make(.progressiveLong, .longRun, "Progressive Long Run", steps, roundUp: false)
        }
        return nil
    }

    // MARK: - Race week

    /// Short runs, a few minutes at race pace early in the week, strides, and the race.
    private func raceWeek() -> [Session] {
        let count = max(1, min(4, days - 1))
        let peak = rows?.map(\.minutes).max() ?? curve.build.map(\.minutes).max() ?? 120
        let total = min(Double(peak) * 0.3, Double(count) * 30)
        var out: [Session] = []
        for n in 0..<count {
            let share = count == 1 ? total : total / Double(count) * (1.25 - 0.5 * Double(n) / Double(count - 1))
            let minutes = max(20, PlanCurve.round5(share))
            if n == 0, count >= 2, level > 0 {
                let workout = sharpener()
                out.append((Self.slot(workout.subtype), workout))
            } else if n == (level == 0 ? 0 : count - 1) {
                out.append(("easy_race", strides(minutes: max(minutes, level == 0 ? 20 : 25), reps: 4)))
            } else {
                out.append((n == count - 1 ? "shakeout_race" : "easy_race", easy(minutes)))
            }
        }
        return out
    }

    /// A few minutes at race pace four or five days out: a reminder, not a workout.
    private func sharpener() -> Workout {
        if config.isMarathonClass {
            return make(.marathonPace, .thresholdRun, "Marathon Pace (3 x 5min)", reps(3, 300, .goal, jog: 120))
        }
        if config.isLongRaceClass {
            return make(.tempo, .thresholdRun, "Tempo Run (3 x 4min)", reps(3, 240, .goal, jog: 120))
        }
        if config.distance >= 7500 {
            let steps = reps(4, 120, .goal, jog: 120)
            return isSubtypeEligible(.tenkPace) ? make(.tenkPace, .thresholdRun, "10K Pace (4 × 120s)", steps)
                                                : make(.threshold, .thresholdRun, "Threshold Run (4 x 2min)", steps)
        }
        let steps = reps(4, 60, .goal, jog: 120)
        return isSubtypeEligible(.fivekPace) ? make(.fivekPace, .intervalRun, "5K Pace (4 × 60s)", steps)
                                             : make(.intervals, .intervalRun, "Intervals (4 x 1min)", steps)
    }

    // MARK: - Building a session

    private func reps(_ count: Int, _ seconds: Double, _ pace: Pace, jog: Double) -> [Step] {
        var steps = [Step(seconds: warm, pace: .warm)]
        for n in 0..<count {
            if n > 0 { steps.append(Step(seconds: jog, pace: .jog)) }
            steps.append(Step(seconds: seconds, pace: pace))
        }
        return steps + [Step(seconds: cool, pace: .cool)]
    }

    private func zone(_ pace: Pace) -> Int? {
        switch pace {
        case .warm, .cool: return nil
        case .jog: return 1
        case .easy: return 2
        case .steady: return 3
        case .threshold, .hill: return 4
        case .fiveK, .stride: return 5
        // Zone 3 is paced as the race itself from the 15K up; the 10K's is zone 4, the 5K's zone 5.
        case .goal: return config.isLongRaceClass ? 3 : config.distance >= 7500 ? 4 : 5
        }
    }

    /// The session as a workout. Its id and key come from its steps, so the same session is
    /// the same workout every time the plan is generated.
    private func make(_ subtype: WorkoutSubtype, _ type: WorkoutType, _ title: String, _ steps: [Step], roundUp: Bool = true) -> Workout {
        var steps = steps
        if roundUp {
            // The warm-up takes the odd minutes, so the run is a round five.
            let total = steps.reduce(0) { $0 + $1.seconds }
            let unit: Double = rows != nil ? 60 : 300
            steps[0].seconds += (total / unit).rounded(.up) * unit - total
        }
        let loadPerMinute: [Int: Double] = [0: 40, 1: 40, 2: 72, 3: 190, 4: 250, 5: 600]
        var load = 0.0, work = 0.0, rest = 0.0
        let intervals = steps.enumerated().map { index, step -> WorkoutInterval in
            let zone = zone(step.pace)
            load += step.seconds / 60 * (loadPerMinute[zone ?? 0] ?? 40)
            let type: IntervalType
            switch step.pace {
            case .warm: type = .warmup
            case .cool: type = .cooldown
            case .jog: type = .recovery
            default: type = .work
            }
            if type == .work { work += step.seconds } else if type == .recovery { rest += step.seconds }
            return WorkoutInterval(id: Int64(index), type: type, duration: step.seconds, distance: 0,
                                   targetType: zone == nil ? .noTarget : .heartRate,
                                   target: zone.map { .heartRateZone(zone: $0) } ?? .noRange(noValue: true))
        }
        let key = "p116." + subtype.rawValue + "." + intervals.map { "\(Int($0.duration))z\($0.zone ?? 0)" }.joined(separator: "-")
        return Workout(id: Self.id(key), title: title, type: type, subtype: subtype, trainingType: .timeBased,
                       targetType: .heartRate, duration: Int64(steps.reduce(0) { $0 + $1.seconds }), distance: 0, key: key,
                       trainingLoad: Int64(load), intervals: intervals, workRestRatio: rest > 0 ? work / rest : 1,
                       workDuration: Int64(work), restDuration: Int64(rest), workDistance: 0, restDistance: 0)
    }

    /// The same session with a shorter warm-up (never under 8 minutes).
    private func shortened(_ workout: Workout, by minutes: Int) -> Workout {
        guard let first = workout.intervals.first, first.type == .warmup || workout.intervals.count == 1 else { return workout }
        let cut = min(Double(minutes * 60), first.duration - 480)
        guard cut >= 60 else { return workout }
        var steps = workout.intervals.map { Step(seconds: $0.duration, pace: pace($0)) }
        steps[0].seconds -= (cut / 60).rounded(.down) * 60
        return make(workout.subtype, workout.type, workout.title, steps, roundUp: false)
    }

    private func pace(_ interval: WorkoutInterval) -> Pace {
        switch (interval.type, interval.zone ?? 0) {
        case (.warmup, _): return .warm
        case (.cooldown, _): return .cool
        case (.recovery, _): return .jog
        case (_, 5): return workoutPace5
        case (_, 4): return config.isLongRaceClass ? .threshold : (config.distance >= 7500 ? .goal : .threshold)
        case (_, 3): return config.isLongRaceClass ? .goal : .steady
        default: return .easy
        }
    }

    private var workoutPace5: Pace { config.distance < 7500 ? .goal : .fiveK }

    /// Above every catalog id, and the same for the same key on every run and device.
    private static func id(_ key: String) -> Int64 {
        var hash: UInt64 = 14695981039346656037
        for byte in key.utf8 { hash = (hash ^ UInt64(byte)) &* 1099511628211 }
        return 1_000_000 + Int64(hash % 8_000_000)
    }

    /// Re-pacing matches a week's runs by workout id: two equal runs in a week get their own.
    private func distinct(_ sessions: [Session]) -> [Session] {
        var seen: Set<Int64> = [], out = sessions
        for index in out.indices {
            var workout = out[index].workout, copy = 1
            while !seen.insert(workout.id).inserted {
                copy += 1
                let w = out[index].workout, key = w.key + "#\(copy)"
                workout = Workout(id: Self.id(key), title: w.title, type: w.type, subtype: w.subtype, trainingType: w.trainingType,
                                  targetType: w.targetType, duration: w.duration, distance: w.distance, key: key,
                                  trainingLoad: w.trainingLoad, intervals: w.intervals, workRestRatio: w.workRestRatio,
                                  workDuration: w.workDuration, restDuration: w.restDuration, workDistance: w.workDistance, restDistance: w.restDistance)
            }
            out[index].workout = workout
        }
        return out
    }

    /// The slot names the day scheduler reads to keep hard days apart.
    private static func slot(_ subtype: WorkoutSubtype) -> String {
        switch subtype {
        case .hillRepeats: return "hill"
        case .timeTrial: return "time_trial"
        case .marathonPace: return "mp_quality"
        case .threshold, .tenkPace: return "threshold"
        case .strides: return "easy_strides"
        case .progression: return "progression"
        default: return "interval"
        }
    }
}
