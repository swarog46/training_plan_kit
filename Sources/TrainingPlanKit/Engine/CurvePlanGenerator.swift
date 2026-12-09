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

    init(config: PlanConfiguration, buildWeeks: Int, trimmed: Int) {
        let range = Self.range(config)
        let recovery = Self.recoveryWeeks(buildWeeks, lastEases: !config.isMarathonClass)
        let steps = Double(max(1, buildWeeks - 2 * recovery.count - 1))
        // A plan cut short is for a runner who has already done its first weeks.
        let head = min(1.15, pow(1.04, Double(trimmed)))
        let start = min(Double(range.week.0) * head, Double(range.week.1))
        let longStart = min(Double(range.long.0) * head, Double(range.long.1))
        let peak = min(Double(range.week.1), start * pow(1.075, steps))
        // A marathon needs its long runs whatever the plan's length.
        let longPeak = config.isMarathonClass ? Double(range.long.1) : min(Double(range.long.1), longStart * pow(1.13, steps))

        var weeks: [Week] = []
        var up = 0.0, resumed = true
        for index in 0..<max(0, buildWeeks) {
            let progress = Double(index) / Double(max(1, buildWeeks - 1))
            if recovery.contains(index), let before = weeks.last {
                weeks.append(Week(minutes: Self.round5(Double(before.minutes) * 0.85),
                                  longRun: Self.round5(Double(before.longRun) * 0.75),
                                  isRecovery: true, progress: progress))
                resumed = false
            } else {
                // The week after a recovery week repeats the one before it.
                let t = steps == 0 ? 1 : min(1, (resumed ? up : max(0, up - 1)) / steps)
                weeks.append(Week(minutes: Self.round5(start + (peak - start) * t),
                                  longRun: Self.round5(longStart + (longPeak - longStart) * t),
                                  progress: progress))
                if resumed { up += 1 }
                resumed = true
            }
        }
        // The load comes off in steps: the last build week is already lighter (the marathon's
        // three-week taper does that by itself).
        if buildWeeks > 3, !config.isMarathonClass, let last = weeks.last {
            let share = config.minTaperPhaseWeeks <= 1 ? 0.8 : 0.92
            weeks[weeks.count - 1].minutes = Self.round5(Double(last.minutes) * share)
            weeks[weeks.count - 1].longRun = Self.round5(Double(last.longRun) * share)
        }
        build = weeks
    }

    /// Every fourth week is a recovery week, as long as a building week still follows it.
    /// Four building weeks would end the build: the third of them is one too, unless the
    /// last already eases off.
    static func recoveryWeeks(_ buildWeeks: Int, lastEases: Bool) -> Set<Int> {
        var weeks = Set(stride(from: 3, to: max(0, buildWeeks - (lastEases ? 2 : 1)), by: 4))
        if !lastEases, buildWeeks >= 8, buildWeeks % 4 == 0 { weeks.insert(buildWeeks - 2) }
        return weeks
    }

    /// Share of the peak week, and of the peak long run, kept in each taper week before race week.
    static func taper(weeksToRace: Int) -> (week: Double, long: Double) {
        weeksToRace >= 2 ? (0.75, 0.70) : (0.62, 0.50)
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
        return Range(week: (w(base.week.0), w(base.week.1)), long: (l(base.long.0), l(base.long.1)))
    }

    private static func usualDays(_ c: PlanConfiguration) -> Int {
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
            rows = [Range(week: (70, 90), long: (40, 50)),
                    Range(week: (90, 120), long: (60, 78)),
                    Range(week: (115, 185), long: (60, 105)),
                    Range(week: (120, 215), long: (60, 125)),
                    Range(week: (150, 270), long: (65, 155)),
                    Range(week: (170, 310), long: (70, 180)),
                    Range(week: (170, 340), long: (70, 200))]
        case .intermediate:
            rows = [Range(week: (108, 130), long: (46, 55)),
                    Range(week: (156, 195), long: (60, 80)),
                    Range(week: (220, 275), long: (85, 105)),
                    Range(week: (210, 285), long: (85, 120)),
                    Range(week: (235, 330), long: (85, 150)),
                    Range(week: (240, 345), long: (90, 175)),
                    Range(week: (240, 385), long: (85, 210))]
        case .advanced:
            rows = [Range(week: (210, 240), long: (70, 80)),
                    Range(week: (210, 258), long: (70, 90)),
                    Range(week: (228, 305), long: (70, 95)),
                    Range(week: (238, 330), long: (80, 115)),
                    Range(week: (255, 355), long: (90, 145)),
                    Range(week: (255, 390), long: (90, 160)),
                    Range(week: (255, 410), long: (90, 200))]
        case .competitive:
            rows = [Range(week: (180, 250), long: (50, 70)),
                    Range(week: (250, 340), long: (70, 100)),
                    Range(week: (300, 400), long: (80, 110)),
                    Range(week: (330, 430), long: (90, 120)),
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
    private lazy var shownBuild = max(1, baseDur + speedDur + peakDur - weeksToTrim)

    private lazy var curve = PlanCurve(config: config, buildWeeks: shownBuild, trimmed: 0)
    /// With a one-week taper the last build week already eases off.
    private lazy var easesEarly = taperDur <= 1 && shownBuild > 3
    private lazy var days = config.trainingDays.count
    private lazy var upWeeks = curve.build.indices.filter { !curve.build[$0].isRecovery && !(easesEarly && $0 == shownBuild - 1) }
    /// 0 beginner … 3 competitive.
    private lazy var level: Int = {
        switch config.runnerLevel { case .beginner: 0; case .intermediate: 1; case .advanced: 2; case .competitive: 3 }
    }()
    /// The rung each ladder was last used at: reps never shrink between building weeks.
    private var lastRung: [String: Int] = [:]
    private var budget: Int?

    override var ownRecoveryWeeks: Set<Int>? { Set(PlanCurve.recoveryWeeks(shownBuild, lastEases: !config.isMarathonClass).map { $0 + weeksToTrim }) }

    override func buildWeek(week generated: Int) {
        let week = max(0, generated - weeksToTrim)   // dropped weeks are never shown
        if generated == actualWeeksToGenerate - 1 {
            workoutsByWeek[generated] = distinct(raceWeek())
        } else if week < shownBuild {
            let easing = easesEarly && week == shownBuild - 1
            workoutsByWeek[generated] = distinct(trainingWeek(curve.build[week], week: week, taper: easing))
        } else if let peak = curve.build.max(by: { $0.minutes < $1.minutes }) {
            let share = PlanCurve.taper(weeksToRace: actualWeeksToGenerate - 1 - generated)
            var target = peak
            target.minutes = PlanCurve.round5(Double(peak.minutes) * share.week)
            target.longRun = max(min(peak.longRun, 60), PlanCurve.round5(Double(peak.longRun) * share.long))
            workoutsByWeek[generated] = distinct(trainingWeek(target, week: week, taper: true))
        }
    }

    // MARK: - A week

    private func trainingWeek(_ target: PlanCurve.Week, week: Int, taper: Bool = false) -> [Session] {
        let up = upWeeks.filter { $0 < week }.count          // building weeks done so far
        let easing = taper || target.isRecovery
        let long = longRun(target, week: week, taper: taper)
        var sessions: [Session] = [("long", long)]
        var slots = days - 1
        guard slots > 0 else { return sessions }
        let hardLong = long.subtype.qualityRank != nil

        // Hard sessions: one a week, two for advanced and Pro runners with four or more days.
        // A long run with race pace in it counts as one of them.
        var kinds = qualityKinds(progress: target.progress, up: up)
        let two = level >= 2 && days >= 4 || level == 1 && days >= 5
        let count = two && !easing && !hardLong && up > 0 ? 2 : 1
        // Race pace is in the long run already: the midweek session is another kind.
        if hardLong, let other = kinds.first(where: { $0 != .racePace }) { kinds = [other] }
        // With two runs a week the second one is whatever the week has left.
        budget = slots == 1 ? target.minutes - long.minutes : nil
        // A beginner's race-pace long run is the week's hard session.
        if hardLong && level == 0 { kinds = [.strides] }
        if target.isRecovery { kinds = [level == 0 ? .strides : .tempo] }
        if taper { kinds = [taperKind] }
        var hadStrides = false
        for kind in kinds.prefix(min(count, slots)) {
            let workout = quality(kind, progress: target.progress, easing: easing)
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
        if !hadStrides, let shortest = lengths.indices.last, slots > 1 || level == 0 || days <= 3 {
            let minutes = min(lengths.remove(at: shortest), 50)
            sessions.append(("easy_strides", strides(minutes: minutes, reps: level == 0 ? 4 : 6)))
        }
        for minutes in lengths { sessions.append(("easy", easy(minutes))) }
        return sessions
    }

    private var minEasy: Int { level == 0 ? 25 : 30 }

    /// Runs of different lengths (so no two are the same run), longest first.
    private func easyLengths(_ minutes: Int, runs: Int, longest: Int, mediumLong: Bool) -> [Int] {
        var left = minutes, out: [Int] = []
        for n in 0..<runs {
            let even = Double(left) / Double(runs - n)
            // Marathon weeks carry a second longish run.
            let tilt = n == 0 && runs > 1 ? (mediumLong ? 1.45 : 1.15) : 1
            let length = max(minEasy, min(longest, PlanCurve.round5(even * tilt)))
            out.append(length)
            left -= length
        }
        return out.sorted(by: >)
    }

    // MARK: - Which hard sessions

    /// The week's hard sessions, the more important first: this week's turn in the phase's
    /// cycle, then the next one. Hills and threshold first, then 5K-effort reps, then the
    /// race's own pace; nothing disappears for long.
    private func qualityKinds(progress: Double, up: Int) -> [Kind] {
        let even = up % 2 == 0
        if level == 0 {
            if progress < 0.3 { return [even ? .strides : .progression] }
            if days <= 2 { return [even ? .progression : (progress < 0.65 ? .hills : .racePace)] }
            if progress < 0.65 { return [even ? .tempo : (config.isLongRaceClass ? .progression : .hills)] }
            return [even ? .racePace : .tempo]
        }
        // In a 5K plan the 5K-effort reps are the race-pace session.
        let short = config.distance < 7500
        let cycle: [Kind]
        if progress < 0.3 {
            cycle = short ? [.hills, .tempo, .racePace] : [.hills, .tempo]
        } else if progress < 0.65 {
            cycle = short ? [.racePace, .tempo, .hills] : config.isMarathonClass ? [.tempo, .racePace, .intervals, .hills]
                                                                                 : [.intervals, .tempo, .racePace, .hills]
        } else {
            cycle = short ? [.racePace, .tempo, .racePace, .hills] : [.racePace, .tempo, .intervals]
        }
        let first = cycle[up % cycle.count]
        return [first, cycle[(up + 1) % cycle.count]].reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    /// The one hard session of a taper week: a little of the race's own pace.
    private var taperKind: Kind {
        .racePace
    }

    // MARK: - Ladders

    /// The rung for this point of the plan: the ladder's top comes with the last build week.
    /// A session never shrinks between building weeks, and a repeat moves one rung ahead.
    private func rung(_ ladder: String, _ range: ClosedRange<Int>, progress: Double, easing: Bool) -> Int {
        if easing { return range.lowerBound }
        let due = range.lowerBound + Int((Double(range.count - 1) * progress).rounded())
        var index = due
        if let last = lastRung[ladder] { index = max(due, min(last + 1, due + 1)) }
        index = min(index, range.upperBound)
        lastRung[ladder] = index
        return index
    }

    private func quality(_ kind: Kind, progress: Double, easing: Bool) -> Workout {
        switch kind {
        case .strides: return strides(minutes: budget.map { max(20, min(40, $0)) } ?? (level == 0 ? 30 : 40), reps: level == 0 ? 4 : 6)
        case .hills: return hills(progress: progress, easing: easing)
        case .tempo: return tempo(progress: progress, easing: easing)
        case .intervals: return intervals(progress: progress, easing: easing)
        case .progression: return progression(progress: progress)
        case .racePace: return racePace(progress: progress, easing: easing)
        }
    }

    private var warm: Double { [10, 12, 15, 15][level] * 60 }
    private var cool: Double { [8, 10, 10, 10][level] * 60 }

    private func hills(progress: Double, easing: Bool) -> Workout {
        let ladder: [(Int, Double, Double)] = [(6, 30, 90), (6, 45, 90), (8, 45, 90), (8, 60, 120), (10, 60, 120), (8, 90, 150), (10, 90, 150)]
        let ranges = [0...2, 1...4, 2...5, 3...6]
        let (n, work, jog) = ladder[rung("hills", ranges[level], progress: min(1, progress / 0.4), easing: easing)]
        return make(.hillRepeats, .intervalRun, "Hill Repeats (\(n) x \(Int(work))s)", reps(n, work, .hill, jog: jog))
    }

    private func tempo(progress: Double, easing: Bool) -> Workout {
        if easing {
            let minutes = [12, 15, 20, 20][level]
            return make(.threshold, .thresholdRun, "Threshold Run (\(minutes)min)", reps(1, Double(minutes) * 60, .threshold, jog: 0))
        }
        let ladder: [(Int, Double, Double)] = [(3, 5, 2), (3, 6, 2), (4, 5, 1.5), (4, 6, 1.5), (3, 8, 2), (2, 12, 2), (3, 10, 2),
                                               (4, 8, 1.5), (2, 15, 3), (3, 12, 2), (2, 20, 3)]
        var range = [0...4, 1...7, 3...9, 4...10][level]
        // Shorter races need less of it.
        if config.distance < 7500 { range = range.lowerBound...(range.upperBound - 2) }
        let (n, minutes, jog) = ladder[rung("tempo", range, progress: progress, easing: false)]
        return make(.threshold, .thresholdRun, "Threshold Run (\(n) x \(Int(minutes))min)", reps(n, minutes * 60, .threshold, jog: jog * 60))
    }

    /// Reps at 5K effort.
    private func intervals(progress: Double, easing: Bool) -> Workout {
        let ladder: [(Int, Double, Double)] = [(6, 1, 1.5), (6, 2, 2), (5, 3, 2), (6, 3, 2), (5, 4, 2), (6, 4, 2), (5, 5, 2.5), (6, 5, 2.5)]
        let (n, minutes, jog) = ladder[rung("intervals", [0...2, 1...5, 2...6, 3...7][level], progress: progress, easing: easing)]
        return make(.intervals, .intervalRun, "Intervals (\(n) x \(Int(minutes))min)", reps(n, minutes * 60, .fiveK, jog: jog * 60))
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
    private func racePace(progress: Double, easing: Bool) -> Workout {
        if config.isMarathonClass {
            guard isSubtypeEligible(.marathonPace) else { return tempo(progress: progress, easing: easing) }
            let ladder: [(Int, Double)] = [(1, 15), (1, 20), (1, 25), (1, 30), (2, 20), (1, 40), (2, 25), (1, 50)]
            let (n, minutes) = ladder[rung("mp", [0...3, 1...5, 2...6, 3...7][level], progress: progress, easing: easing)]
            let title = n == 1 ? "Marathon Pace (\(Int(minutes))min)" : "Marathon Pace (\(n) x \(Int(minutes))min)"
            return make(.marathonPace, .thresholdRun, title, reps(n, minutes * 60, .goal, jog: 180))
        }
        if config.isLongRaceClass {
            let ladder: [(Int, Double, Double)] = [(3, 6, 2), (3, 8, 2), (2, 12, 3), (3, 10, 2), (2, 15, 3), (3, 12, 3), (2, 20, 3)]
            let (n, minutes, jog) = ladder[rung("hmp", [0...2, 1...4, 2...6, 3...6][level], progress: progress, easing: easing)]
            return make(.tempo, .thresholdRun, "Tempo Run (\(n) x \(Int(minutes))min)", reps(n, minutes * 60, .goal, jog: jog * 60))
        }
        if config.distance >= 7500 {
            let ladder: [(Int, Double, Double)] = [(3, 4, 2), (4, 4, 2), (4, 5, 2), (5, 5, 2), (4, 6, 2), (5, 6, 2), (3, 10, 3), (4, 8, 2)]
            let (n, minutes, jog) = ladder[rung("10k", [0...2, 1...5, 2...7, 3...7][level], progress: progress, easing: easing)]
            let steps = reps(n, minutes * 60, .goal, jog: jog * 60)
            return isSubtypeEligible(.tenkPace)
                ? make(.tenkPace, .thresholdRun, "10K Pace (\(n) × \(Int(minutes * 60))s)", steps)
                : make(.threshold, .thresholdRun, "Threshold Run (\(n) x \(Int(minutes))min)", steps)
        }
        let ladder: [(Int, Double, Double)] = [(4, 2, 2), (5, 2, 2), (6, 2, 2), (5, 3, 2), (6, 3, 2), (4, 4, 2.5), (5, 4, 2.5)]
        let (n, minutes, jog) = ladder[rung("5k", [0...2, 1...4, 2...6, 3...6][level], progress: progress, easing: easing)]
        let steps = reps(n, minutes * 60, .goal, jog: jog * 60)
        return isSubtypeEligible(.fivekPace)
            ? make(.fivekPace, .intervalRun, "5K Pace (\(n) × \(Int(minutes * 60))s)", steps)
            : make(.intervals, .intervalRun, "Intervals (\(n) x \(Int(minutes))min)", steps)
    }

    private func strides(minutes: Int, reps count: Int) -> Workout {
        var steps = [Step(seconds: Double(minutes * 60 - count * 60), pace: .easy)]
        for _ in 0..<count { steps += [Step(seconds: 20, pace: .stride), Step(seconds: 40, pace: .jog)] }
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
        guard !taper, !target.isRecovery, target.progress >= (config.isMarathonClass ? 0.4 : 0.55), let fromEnd = Array(upWeeks.reversed()).firstIndex(of: week) else { return plain }
        // The marathon's longest run stays easy; up to the half the last one is the dress rehearsal.
        guard level > 0 || fromEnd <= 2 else { return plain }
        if !config.isMarathonClass || fromEnd % 2 == 1 { return racePaceLong(target, fromEnd: fromEnd) ?? plain }
        // The marathon's other long runs, the longest included, finish at marathon pace.
        guard level > 0, target.progress >= 0.65, isSubtypeEligible(.raceRehearsalM) else { return plain }
        let finish = max(10, [0, 20, 25, 30][level] - fromEnd / 2 * 5)
        return make(.raceRehearsalM, .longRun, "Race Rehearsal (\(finish)min @ MP)",
                    [Step(seconds: Double((target.longRun - finish - 10) * 60), pace: .easy),
                     Step(seconds: Double(finish * 60), pace: .goal), Step(seconds: 600, pace: .easy)], roundUp: false)
    }

    /// A long run with the race's pace in it: easy first, blocks at goal pace with 5 easy
    /// minutes between, 10 easy to finish.
    private func racePaceLong(_ target: PlanCurve.Week, fromEnd: Int) -> Workout? {
        let ladder: [(Int, Int)]
        let range: ClosedRange<Int>
        let subtype: WorkoutSubtype, name: String
        var length = target.longRun
        if config.distance < 7500 {
            return nil
        } else if config.isMarathonClass {
            ladder = [(1, 15), (1, 20), (1, 30), (2, 20), (2, 25), (2, 30), (3, 20)]
            range = [0...2, 1...4, 2...5, 3...6][level]
            (subtype, name) = (.raceRehearsalM, "MP")
            length = PlanCurve.round5(Double(length) * 0.9)
        } else if config.isLongRaceClass {
            ladder = [(1, 15), (2, 10), (2, 15), (3, 10), (2, 20), (3, 15)]
            range = config.distance < 20000 ? [0...1, 0...3, 1...4, 1...4][level] : [0...2, 1...4, 2...5, 2...5][level]
            (subtype, name) = (.raceRehearsalHM, "HMP")
        } else {
            guard level > 0 else { return nil }
            ladder = [(1, 10), (1, 15), (2, 10)]
            range = 0...(level == 1 ? 1 : 2)
            (subtype, name) = (.raceRehearsal10K, "10KP")
        }
        // The nearer the race, the bigger the block.
        let top = max(range.lowerBound, range.upperBound - (config.isMarathonClass ? fromEnd / 2 : fromEnd))
        for index in stride(from: top, through: range.lowerBound, by: -1) {
            let (n, minutes) = ladder[index]
            let lead = length - n * minutes - (n - 1) * 5 - 10
            guard lead >= 25 else { continue }
            let eligible = isSubtypeEligible(subtype)
            // Without the race-pace sessions the fast part is steady running.
            let pace: Pace = eligible ? .goal : .steady
            var steps = [Step(seconds: Double(lead * 60), pace: .easy)]
            for block in 0..<n {
                if block > 0 { steps.append(Step(seconds: 300, pace: .easy)) }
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
        let peak = curve.build.map(\.minutes).max() ?? 120
        let total = min(Double(peak) * 0.34, Double(count) * 38)
        var out: [Session] = []
        for n in 0..<count {
            let share = count == 1 ? total : total / Double(count) * (1.25 - 0.5 * Double(n) / Double(count - 1))
            let minutes = max(20, PlanCurve.round5(share))
            if n == 0, count >= 2, level > 0 {
                let workout = sharpener()
                out.append((Self.slot(workout.subtype), workout))
            } else if n == (count >= 3 && level > 0 ? 1 : count == 2 && level > 0 ? -1 : 0) {
                out.append(("easy_race", strides(minutes: minutes, reps: 4)))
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
            steps[0].seconds += (total / 300).rounded(.up) * 300 - total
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
