//
//  CurvePlanGenerator.swift
//  TrainingPlanKit
//
//  One planner for every race plan, at any length. A plan is two curves (weekly minutes and
//  the long run) and a fixed week: the long run, one or two quality sessions from the
//  catalog, and easy runs that fill the week up to its minutes.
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
        let recovery = Self.recoveryWeeks(buildWeeks)
        let steps = Double(max(1, buildWeeks - recovery.count - 1))
        // A plan cut short is for a runner who has already done its first weeks.
        let head = min(1.15, pow(1.04, Double(trimmed)))
        let start = min(Double(range.week.0) * head, Double(range.week.1))
        let longStart = min(Double(range.long.0) * head, Double(range.long.1))
        let peak = min(Double(range.week.1), start * pow(1.075, steps))
        let longPeak = min(Double(range.long.1), longStart * pow(1.13, steps))

        var weeks: [Week] = []
        var up = 0.0
        for index in 0..<max(0, buildWeeks) {
            let progress = Double(index) / Double(max(1, buildWeeks - 1))
            if recovery.contains(index), let before = weeks.last {
                weeks.append(Week(minutes: Self.round5(Double(before.minutes) * 0.85),
                                  longRun: Self.round5(Double(before.longRun) * 0.75),
                                  isRecovery: true, progress: progress))
            } else {
                let t = steps == 0 ? 1 : min(1, up / steps)
                weeks.append(Week(minutes: Self.round5(start + (peak - start) * t),
                                  longRun: Self.round5(longStart + (longPeak - longStart) * t),
                                  progress: progress))
                up += 1
            }
        }
        // The load comes off in steps: the last build week is already lighter (the marathon's
        // three-week taper does that by itself).
        if buildWeeks > 3, !config.isMarathonClass, let last = weeks.last {
            weeks[weeks.count - 1].minutes = Self.round5(Double(last.minutes) * 0.86)
            weeks[weeks.count - 1].longRun = Self.round5(Double(last.longRun) * 0.85)
        }
        build = weeks
    }

    /// At most three building weeks in a row; the last build week is always one of them.
    static func recoveryWeeks(_ buildWeeks: Int) -> Set<Int> {
        guard buildWeeks > 4 else { return [] }
        let count = (buildWeeks - 3 + 3) / 4
        let building = buildWeeks - count
        var out = Set<Int>(), index = 0
        for block in 0..<count {
            // Earlier blocks take the extra week.
            index += building / (count + 1) + (block < building % (count + 1) ? 1 : 0)
            out.insert(index)
            index += 1
        }
        return out
    }

    /// Share of the peak week, and of the peak long run, kept in each taper week before race week.
    static func taper(weeksToRace: Int) -> (week: Double, long: Double) {
        weeksToRace >= 2 ? (0.75, 0.70) : (0.60, 0.50)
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
            rows = [Range(week: (62, 90), long: (32, 48)),
                    Range(week: (90, 125), long: (60, 70)),
                    Range(week: (115, 185), long: (60, 100)),
                    Range(week: (120, 205), long: (60, 115)),
                    Range(week: (150, 270), long: (65, 155)),
                    Range(week: (165, 310), long: (65, 180)),
                    Range(week: (170, 340), long: (70, 200))]
        case .intermediate:
            rows = [Range(week: (105, 150), long: (45, 60)),
                    Range(week: (150, 200), long: (60, 75)),
                    Range(week: (205, 270), long: (70, 105)),
                    Range(week: (205, 280), long: (75, 120)),
                    Range(week: (230, 330), long: (80, 155)),
                    Range(week: (235, 350), long: (85, 175)),
                    Range(week: (240, 385), long: (85, 210))]
        case .advanced:
            rows = [Range(week: (205, 260), long: (60, 78)),
                    Range(week: (210, 285), long: (70, 95)),
                    Range(week: (228, 315), long: (75, 102)),
                    Range(week: (238, 340), long: (80, 115)),
                    Range(week: (254, 360), long: (90, 148)),
                    Range(week: (254, 400), long: (90, 170)),
                    Range(week: (256, 415), long: (92, 205))]
        case .competitive:
            rows = [Range(week: (180, 305), long: (50, 80)),
                    Range(week: (250, 360), long: (70, 105)),
                    Range(week: (300, 430), long: (80, 120)),
                    Range(week: (350, 480), long: (90, 115)),
                    Range(week: (400, 560), long: (95, 160)),
                    Range(week: (415, 555), long: (100, 160)),
                    Range(week: (440, 610), long: (100, 200))]
        }
        return rows[column]
    }
}

final class CurvePlanGenerator: PlanGeneratorV3 {
    private typealias Session = (type: String, workout: Workout)

    private lazy var buildWeeks = baseDur + speedDur + peakDur - weeksToTrim
    private lazy var curve = PlanCurve(config: config, buildWeeks: buildWeeks, trimmed: weeksToTrim)
    private lazy var pool: [Workout] = filteredIntervals + filteredThresholds
        + filterWorkoutsBySubtypeV3(workouts: workoutPool, subtypes: [.progression])
    private var lastUse: [String: Int] = [:]
    private var lastDose: [WorkoutSubtype: Double] = [:]
    private lazy var days = config.trainingDays.count

    override var ownRecoveryWeeks: Set<Int>? {
        Set(PlanCurve.recoveryWeeks(buildWeeks).map { $0 + weeksToTrim })
    }

    override func buildWeek(week: Int) {
        let index = week - weeksToTrim
        guard index >= 0 else { return }
        if week == actualWeeksToGenerate - 1 {
            workoutsByWeek[week] = raceWeek()
        } else if index < buildWeeks {
            workoutsByWeek[week] = trainingWeek(curve.build[index], week: week)
        } else if let peak = curve.build.max(by: { $0.minutes < $1.minutes }) {
            let share = PlanCurve.taper(weeksToRace: actualWeeksToGenerate - 1 - week)
            var target = peak
            target.minutes = PlanCurve.round5(Double(peak.minutes) * share.week)
            target.longRun = max(min(peak.longRun, 60), PlanCurve.round5(Double(peak.longRun) * share.long))
            workoutsByWeek[week] = trainingWeek(target, week: week, taper: true)
        }
    }

    // MARK: - A week

    private func trainingWeek(_ target: PlanCurve.Week, week: Int, taper: Bool = false) -> [Session] {
        let phase = determinePhaseV3(weekIndex: week, baseDur: baseDur, speedDur: speedDur, peakDur: peakDur, taperDur: taperDur).phase
        let long = longRun(target, week: week, phase: phase)
        var sessions: [Session] = [("long", long)]
        var left = target.minutes - long.minutes
        var slots = days - 1
        let hardLong = ![.steadyLong, .long, .easy].contains(long.subtype)

        // Quality: one hard session, a second from 4 days on for the fitter levels.
        var kinds = qualityKinds(phase: phase, week: week)
        let wanted: Int
        if slots == 0 { wanted = 0 }
        else if target.isRecovery || hardLong || config.runnerLevel == .beginner || config.runnerLevel == .intermediate || slots < 3 { wanted = 1 }
        else { wanted = 2 }
        let opening = index(of: week) == 0 && config.runnerLevel == .beginner
        if opening || target.isRecovery && config.runnerLevel == .beginner { kinds = [[.strides]] }
        var hard: Set<WorkoutSubtype> = []
        for n in 0..<(opening ? min(1, wanted) : wanted) {
            let share = Double(left) / Double(slots)
            let ceiling = min(config.runnerLevel == .competitive ? 75 : 65, left - (slots - 1) * minEasy)
            let kind = kinds[min(n, kinds.count - 1)].filter { !hard.contains($0) }
            let length = max(minEasy + 5, min(ceiling, Int(share * (slots > 1 ? 1.15 : 1))))
            guard let session = quality(kind, minutes: length, ceiling: max(ceiling, 40), target: target, taper: taper, week: week) else { continue }
            sessions.append(session)
            hard.insert(session.workout.subtype)
            left -= session.workout.minutes
            slots -= 1
        }

        // Easy runs take what is left; one a little longer than the others.
        guard slots > 0 else { return sessions }
        let longestEasy = min(long.minutes - 5, config.runnerLevel == .competitive ? 100 : 85)
        for n in 0..<slots {
            let even = Double(left) / Double(slots - n)
            // Marathon weeks carry a second longish run every other week.
            let mediumLong = config.isMarathonClass && config.runnerLevel != .beginner && !target.isRecovery && !taper && index(of: week) % 2 == 1
            let tilt = n == 0 && slots > 1 ? (mediumLong ? 1.6 : 1.15) : 1
            let minutes = max(minEasy, min(longestEasy, PlanCurve.round5(even * tilt)))
            let light = !opening && n == slots - 1 && !target.isRecovery && minutes <= 55 && (slots > 1 || config.runnerLevel == .beginner)
            // For the intermediate runner every third of those is a progression run.
            let faster = light && config.runnerLevel == .intermediate && !hardLong && !taper && index(of: week) % 3 == 2
            if faster, let run = quality([.progression], minutes: max(minutes, 40), ceiling: 55, target: target, taper: false, week: week) {
                sessions.append(run)
            } else {
                sessions.append(easy(minutes, strides: light, week: week))
            }
            left -= minutes
        }
        return sessions
    }

    private var minEasy: Int { config.runnerLevel == .beginner ? 25 : 30 }
    private func index(of week: Int) -> Int { week - weeksToTrim }

    private func easy(_ minutes: Int, strides: Bool, week: Int) -> Session {
        if strides, let run = freshest([.strides], near: minutes, within: 4, week: week) { return ("easy_strides", run) }
        let subtype: WorkoutSubtype = minutes >= 80 ? .mediumLong : .easy
        return ("easy", sized(plainRun(subtype, minutes: minutes) ?? easyRuns[0], minutes))
    }

    // MARK: - The long run

    private func longRun(_ target: PlanCurve.Week, week: Int, phase: TrainingPhase) -> Workout {
        let steady = sized(plainRun(.steadyLong, minutes: target.longRun) ?? longRuns[0], target.longRun)
        // Race pace inside the long run: every other peak week, never in a recovery week.
        let fromPeak = (baseDur + speedDur + peakDur - 1) - week
        if config.distance < 7500 {
            // A 5K plan's longest run is easy; the advanced runner's is a long run until the peak block.
            return config.runnerLevel == .advanced && phase != .peak && phase != .taper && target.longRun >= 60 ? steady : shortLong(target.longRun)
        }
        // Every other speed week the fitter runner finishes the long run faster than it began.
        if phase == .speed, !target.isRecovery, config.isLongRaceClass, config.runnerLevel != .beginner, index(of: week) % 2 == 0 || config.runnerLevel == .competitive,
           let faster = workoutPool.filter({ $0.subtype == .progressiveLong && abs($0.minutes - target.longRun) <= 10 })
               .min(by: { abs($0.minutes - target.longRun) < abs($1.minutes - target.longRun) }) {
            return sized(faster, target.longRun)
        }
        guard phase == .peak, !target.isRecovery, fromPeak >= 0 else { return steady }
        let upFromPeak = curve.build[(index(of: week))...].filter { !$0.isRecovery }.count - 1
        // The marathon's longest run stays easy; up to the half the last one is the dress rehearsal.
        guard (config.isMarathonClass ? upFromPeak % 2 == 1 : config.distance >= 20000 || upFromPeak % 2 == 0) || config.runnerLevel == .competitive && (upFromPeak > 0 || !config.isMarathonClass),
              let subtype = rehearsalSubtype, isSubtypeEligible(subtype) else { return steady }
        let length = config.isMarathonClass ? PlanCurve.round5(Double(target.longRun) * 0.88) : target.longRun
        let near = workoutPool.filter {
            $0.subtype == subtype && abs($0.minutes - length) <= 15
                && (config.runnerLevel != .beginner || !config.isMarathonClass || abs(racePaceSeconds($0) - 60 * 60) < 60)
        }
        // The race-pace part grows as the race comes near; beginners stay on the shorter ones.
        let sorted = near.sorted { racePaceSeconds($0) < racePaceSeconds($1) }
        guard !sorted.isEmpty else { return steady }
        let reach = config.runnerLevel == .beginner ? 1.0 : config.runnerLevel == .intermediate ? 0.65 : 0.9
        let at = Double(sorted.count - 1) * reach * max(0.3, 1 - Double(upFromPeak) * (config.isMarathonClass ? 0.12 : 0.2))
        return sized(sorted[Int(at)], length)
    }

    /// A 5K plan's longest run is an easy run.
    private func shortLong(_ minutes: Int) -> Workout {
        sized(plainRun(.easy, minutes: minutes) ?? easyRuns[0], minutes)
    }

    private var rehearsalSubtype: WorkoutSubtype? {
        if config.isUltraClass { return nil }
        if config.isMarathonClass { return config.distance == 42195 ? .raceRehearsalM : .fastFinish }
        if config.distance == 21097 { return .raceRehearsalHM }
        if config.isLongRaceClass { return .fastFinish }
        return config.distance >= 7500 && config.runnerLevel != .beginner ? .raceRehearsal10K : nil
    }

    private func racePaceSeconds(_ w: Workout) -> Double {
        w.intervals.filter { $0.type == .work && ($0.zone ?? 0) >= 3 }.reduce(0) { $0 + $1.duration }
    }

    // MARK: - Quality sessions

    /// The week's sessions in order of importance, each a list of kinds to take turns from.
    private func qualityKinds(phase: TrainingPhase, week: Int) -> [[WorkoutSubtype]] {
        let beginner = config.runnerLevel == .beginner
        let first: [WorkoutSubtype], second: [WorkoutSubtype]
        switch phase {
        case .base:
            first = beginner ? (days == 2 ? [.strides, .strides, .progression] : [.strides, .hillRepeats, .progression])
                : config.runnerLevel == .competitive ? [.hillRepeats, .threshold, .hillRepeats, .ladderIntervals] : [.hillRepeats, .threshold]
            second = [.progression]
        case .speed:
            if isTimeTrial(week) { return [[.timeTrial], [.progression]] }
            if config.isLongRaceClass {
                first = beginner ? [.progression, .hillRepeats, .threshold] : config.isMarathonClass ? [.threshold, .intervals] : [.threshold, .intervals, .mileRepeats]
                second = [.hillRepeats, .intervals]
            } else {
                first = beginner ? [.hillRepeats, .strides, .progression] : [.intervals, .threshold]
                second = [.threshold, .hillRepeats]
            }
        case .peak, .taper, .race:
            if config.isMarathonClass {
                first = beginner ? [.threshold, .marathonPace] : [.marathonPace, .threshold]
                second = [.threshold, .intervals]
            } else if config.isLongRaceClass {
                first = beginner ? [.threshold, .progression] : config.runnerLevel == .competitive ? [.threshold, .mileRepeats] : [.threshold]
                second = [.intervals]
            } else if config.distance >= 7500 {
                first = beginner ? [.tenkPace, .threshold] : [.tenkPace, .intervals]
                second = [.threshold]
            } else {
                first = beginner ? [.threshold, .strides] : [.fivekPace, .intervals]
                second = [.threshold]
            }
        }
        let turn = index(of: week)
        func from(_ list: [WorkoutSubtype]) -> [WorkoutSubtype] { list.indices.map { list[($0 + turn) % list.count] } }
        return [from(first), from(second)]
    }

    /// A time trial halfway through the speed block re-sets the paces.
    private func isTimeTrial(_ week: Int) -> Bool {
        guard speedDur >= 3 else { return false }
        let building = (baseDur..<(baseDur + speedDur)).filter { $0 >= weeksToTrim && !curve.build[index(of: $0)].isRecovery }
        guard !building.isEmpty else { return false }
        return week == building[building.count / 2]
    }

    private func quality(_ kinds: [WorkoutSubtype], minutes: Int, ceiling: Int, target: PlanCurve.Week, taper: Bool, week: Int) -> Session? {
        let wanted = taper || target.isRecovery ? min(minutes, 45) : minutes
        for subtype in kinds where isSubtypeEligible(subtype) && !(target.isRecovery && subtype == .marathonPace) {
            let length = subtype == .hillRepeats ? min(wanted, 48) : wanted
            let source = subtype == .strides ? easyRuns : pool
            var fits = source.filter { $0.subtype == subtype && $0.minutes <= ceiling && abs($0.minutes - length) <= 14 }
            if fits.isEmpty, let shortest = source.filter({ $0.subtype == subtype && $0.minutes <= ceiling }).min(by: { abs($0.minutes - length) < abs($1.minutes - length) }) {
                fits = [shortest]
            }
            if restGatedSubtypes.contains(subtype) { fits = filterIntervalsByMaxRest(fits, maxRest: config.profile.intervalRestCapSeconds) }
            // No hard-breathing work while recovering, tapering or just starting.
            if taper || target.isRecovery || index(of: week) < 2 { fits = fits.filter { subtype == .strides || !hasZone5($0) } }
            if subtype == .progression { fits = fits.filter(progressionStartsEasy) }
            guard !fits.isEmpty else { continue }
            if subtype == .intervals, config.runnerLevel != .beginner, !taper, !target.isRecovery {
                let hard = fits.filter(isRealZ5)
                if !hard.isEmpty { fits = hard }
            }
            if subtype == .timeTrial {
                let most = config.runnerLevel == .beginner ? 15 : 20
                let short = source.filter { $0.subtype == .timeTrial && $0.hardSeconds <= Double(most * 60) }
                if !short.isEmpty { fits = short }
            }
            // The hard minutes grow through the plan and never shrink between building weeks;
            // recovery and taper weeks take the lightest form.
            let doses = source.filter { $0.subtype == subtype }.map(\.hardSeconds)
            let low = fits.map(\.hardSeconds).min() ?? 0, high = min(fits.map(\.hardSeconds).max() ?? 0, doses.max() ?? 0)
            let easing = taper || target.isRecovery
            let reach = easing ? 0 : config.runnerLevel == .beginner ? 0.6 * target.progress : 0.1 + 0.8 * target.progress
            let wantedDose = max(low + (high - low) * reach, easing ? 0 : min(lastDose[subtype] ?? 0, high))
            let pick = fits.min {
                func cost(_ w: Workout) -> Double {
                    let recent = week - max(lastUse[w.key] ?? -99, lastUse[w.title] ?? -99) <= 3
                    return abs(w.hardSeconds - wantedDose) + (recent ? 150 : 0) + Double(abs(w.minutes - length)) * 4
                }
                return (cost($0), $0.key) < (cost($1), $1.key)
            }!
            if !easing { lastDose[subtype] = pick.hardSeconds }
            lastUse[pick.key] = week
            lastUse[pick.title] = week
            return (Self.slot(subtype), pick)
        }
        return nil
    }

    /// The slot names the day scheduler reads to keep hard days apart.
    private static func slot(_ subtype: WorkoutSubtype) -> String {
        switch subtype {
        case .hillRepeats: return "hill"
        case .timeTrial: return "time_trial"
        case .mileRepeats: return "mile_repeats"
        case .marathonPace: return "mp_quality"
        case .threshold, .tenkPace: return "threshold"
        case .strides: return "easy_strides"
        case .progression: return "progression"
        default: return "interval"
        }
    }

    private func freshest(_ subtypes: Set<WorkoutSubtype>, near minutes: Int, within: Int, week: Int) -> Workout? {
        let pick = workoutPool.filter { subtypes.contains($0.subtype) && abs($0.minutes - minutes) <= within }
            .min { (lastUse[$0.title] ?? -99, $0.key) < (lastUse[$1.title] ?? -99, $1.key) }
        if let pick { lastUse[pick.key] = week; lastUse[pick.title] = week }
        return pick
    }

    // MARK: - Race week

    /// Short runs with the race as the last run of the week.
    private func raceWeek() -> [Session] {
        let count = max(1, min(4, days - 1))
        let peak = curve.build.map(\.minutes).max() ?? 120
        let total = min(Double(peak) * 0.34, Double(count) * 38)
        var out: [Session] = []
        // A few fast strides first, a short easy run last.
        let lengths = (0..<count).map { n in count == 1 ? total : total / Double(count) * (n == count - 1 ? 0.7 : 1 + 0.3 / Double(count - 1)) }
        for (n, minutes) in lengths.enumerated() {
            let size = max(20, PlanCurve.round5(minutes))
            if n == 0, count > 2, config.runnerLevel != .beginner,
               let quicker = workoutPool.filter({ $0.subtype == .progression && progressionStartsEasy($0) && $0.minutes <= 45 }).min(by: { ($0.minutes, $0.key) < ($1.minutes, $1.key) }) {
                out.append(("progressive_race", quicker))
                continue
            }
            let strides = n == min(1, count - 1) && count != 1 || count == 1
            if strides, let run = freshest([.strides], near: size, within: 6, week: actualWeeksToGenerate) {
                out.append(("easy_race", run))
            } else {
                out.append((n == count - 1 ? "shakeout_race" : "easy_race", sized(plainRun(.easy, minutes: size) ?? easyRuns[0], size)))
            }
        }
        return out
    }

    private func sized(_ workout: Workout, _ minutes: Int) -> Workout {
        rescaledV3(workout, toSeconds: Int64(minutes * 60))
    }
}
