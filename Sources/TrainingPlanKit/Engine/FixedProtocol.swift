//
//  FixedProtocol.swift
//  TrainingPlanKit
//
//  Beginner plans written out week by week instead of selected from the
//  catalog: Walk to Run, 5K to 10K, Return to Running. Their sessions are
//  built in code from two shapes, run/walk repeats and a continuous run, in
//  the same form as the catalog's Couch-to-5K templates.
//

import Foundation

/// One session of a fixed protocol.
public enum ProtocolSession: Equatable {
    /// `reps` runs of `run` seconds, a `walk` of seconds after each but the last.
    case runWalk(reps: Int, run: Int, walk: Int)
    /// A continuous run.
    case run(minutes: Int)
    /// Runs of different lengths, seconds run and walk in turn.
    case mixed([Int])

    static let walkBefore = 300.0, walkAfter = 300.0

    public var title: String {
        switch self {
        case .runWalk(let reps, let run, _): return "Run/Walk (\(reps) x \(run % 60 == 0 ? "\(run / 60)min" : "\(run)s"))"
        case .run(let minutes): return "Run \(minutes) min"
        case .mixed(let parts): return "Run/Walk (\(Int(runSeconds) / 60)min in \((parts.count + 1) / 2))"
        }
    }

    /// Seconds running.
    var runSeconds: Double {
        switch self {
        case .runWalk(let reps, let run, _): return Double(reps * run)
        case .run(let minutes): return Double(minutes * 60)
        case .mixed(let parts): return Double(stride(from: 0, to: parts.count, by: 2).reduce(0) { $0 + parts[$1] })
        }
    }

    /// `byFeel`: runs carry no heart-rate target. A new runner's heart rate is past zone 2 at
    /// any jog, so the watch would only ever say slow down.
    func workout(id: Int64, key: String, byFeel: Bool = false) -> Workout {
        let run = { (seconds: Double) in byFeel ? Part.walk(.work, seconds) : Part.run(seconds) }
        var parts = [Part.walk(.warmup, Self.walkBefore)]
        switch self {
        case .runWalk(let reps, let seconds, let walk):
            for rep in 0..<reps {
                parts.append(run(Double(seconds)))
                if rep < reps - 1 { parts.append(.walk(.rest, Double(walk))) }
            }
        case .run(let minutes):
            parts.append(run(Double(minutes * 60)))
        case .mixed(let seconds):
            for (n, length) in seconds.enumerated() { parts.append(n % 2 == 0 ? run(Double(length)) : .walk(.rest, Double(length))) }
        }
        parts.append(.walk(.cooldown, Self.walkAfter))

        let intervals = parts.enumerated().map { index, part in
            WorkoutInterval(id: Int64(index), type: part.type, duration: part.seconds, distance: 0,
                            targetType: part.targetType, target: part.target)
        }
        let total = parts.reduce(0) { $0 + $1.seconds }
        let walked = total - runSeconds
        let isContinuous = { if case .run = self { return true } else { return false } }()
        return Workout(id: id, title: title,
                       type: isContinuous ? .easyRun : .intervalRun, subtype: isContinuous || byFeel ? .easy : .intervals,
                       trainingType: .timeBased, targetType: byFeel ? .noTarget : .heartRate,
                       duration: Int64(total), distance: 0, key: key,
                       // The catalog's Couch-to-5K load: easy running 2.2 a second, walking 0.8.
                       trainingLoad: Int64((runSeconds * 2.2 + walked * 0.8).rounded()),
                       intervals: intervals,
                       workRestRatio: walked > 0 ? runSeconds / walked : 1,
                       workDuration: Int64(runSeconds), restDuration: Int64(walked - Self.walkBefore - Self.walkAfter),
                       workDistance: 0, restDistance: 0)
    }
}

/// A stretch of a protocol session: easy running by heart rate, or walking with no target.
private struct Part {
    let type: IntervalType
    let seconds: Double
    let targetType: TargetType
    let target: TargetRange

    static func run(_ seconds: Double) -> Part {
        Part(type: .work, seconds: seconds, targetType: .heartRate, target: .heartRateZone(zone: 2))
    }

    static func walk(_ type: IntervalType, _ seconds: Double) -> Part {
        Part(type: type, seconds: seconds, targetType: .noTarget, target: .noRange(noValue: true))
    }
}

/// A plan as a fixed list of weeks, each a list of sessions in day order.
public struct FixedProtocol: Equatable {
    /// Stable prefix for its workouts' keys and ids.
    public let key: String
    let idBase: Int64
    public let weeks: [[ProtocolSession]]

    /// The sessions of a week (0-based) as workouts. The 1.16 versions run by feel.
    func workouts(week: Int) -> [Workout] {
        weeks[week].enumerated().map { day, session in
            session.workout(id: idBase + Int64(week * 10 + day), key: "\(key)_w\(week + 1)d\(day + 1)", byFeel: key.hasSuffix("_116"))
        }
    }

    /// Its weeks in order with each of `repeated` (0-based) done twice: "repeat this week".
    func order(repeating repeated: [Int]) -> [Int] {
        weeks.indices.flatMap { repeated.contains($0) ? [$0, $0] : [$0] }
    }

    /// Brisk walking with short jogs, for a runner who can't yet start Couch to 5K: six weeks
    /// that end on its first session (8 x 1 min with 90 s walks).
    public static let walkToRun = FixedProtocol(key: "walk_to_run", idBase: 70_000, weeks: [
        week(.runWalk(reps: 6, run: 30, walk: 150)),
        week(.runWalk(reps: 8, run: 30, walk: 120)),
        week(.runWalk(reps: 10, run: 30, walk: 90)),
        week(.runWalk(reps: 6, run: 60, walk: 120)),
        week(.runWalk(reps: 8, run: 60, walk: 120)),
        week(.runWalk(reps: 8, run: 60, walk: 90)),
    ])

    /// From 30 minutes of running to a 10K in eight weeks: two steady runs and one longer run
    /// that grows by five minutes a week, a lighter week four, and the 10K itself to finish.
    public static let fiveToTenK = FixedProtocol(key: "five_to_ten_k", idBase: 71_000, weeks: [
        [.run(minutes: 30), .run(minutes: 30), .run(minutes: 35)],
        [.run(minutes: 30), .run(minutes: 32), .run(minutes: 40)],
        [.run(minutes: 32), .run(minutes: 35), .run(minutes: 45)],
        [.run(minutes: 30), .run(minutes: 30), .run(minutes: 40)],
        [.run(minutes: 35), .run(minutes: 35), .run(minutes: 50)],
        [.run(minutes: 35), .run(minutes: 38), .run(minutes: 55)],
        [.run(minutes: 35), .run(minutes: 40), .run(minutes: 60)],
        [.run(minutes: 30), .run(minutes: 25)],
    ])

    /// Back to steady running after time away (injury, illness, a long break): run/walk for
    /// a week, then continuous runs from 15 minutes back to 30. Weekly running climbs
    /// 43, 55, 68, 80 minutes: quick, because the runner is regaining, not building.
    public static let returnToRunning = FixedProtocol(key: "return_to_running", idBase: 72_000, weeks: [
        [.runWalk(reps: 5, run: 120, walk: 60), .runWalk(reps: 5, run: 180, walk: 60), .runWalk(reps: 6, run: 180, walk: 60)],
        [.run(minutes: 15), .runWalk(reps: 4, run: 300, walk: 60), .run(minutes: 20)],
        [.run(minutes: 20), .run(minutes: 22), .run(minutes: 26)],
        [.run(minutes: 25), .run(minutes: 25), .run(minutes: 30)],
    ])

    /// A week's sessions on the runner's days, Monday first, in the order written; the week's
    /// longest run takes the long-run day when the week has one.
    static func days(for sessions: [Workout], on trainingDays: [Int], longDay: Int) -> [(workout: Workout, dayOfWeek: Int)] {
        var days = trainingDays.sorted { ($0 + 6) % 7 < ($1 + 6) % 7 }.prefix(sessions.count).map { $0 }   // 0 = Sunday, last
        var ordered = sessions
        let durations = Set(sessions.map(\.duration))
        if durations.count > 1, let long = days.firstIndex(of: longDay),
           let longest = ordered.indices.max(by: { ordered[$0].duration < ordered[$1].duration }) {
            ordered.append(ordered.remove(at: longest))
            days.append(days.remove(at: long))
        }
        return zip(ordered, days).map { ($0, $1) }
    }

    /// A week that repeats one session on each of three days.
    fileprivate static func week(_ session: ProtocolSession) -> [ProtocolSession] { [session, session, session] }
}

/// Runs a FixedProtocol: a shorter plan starts deeper into it, a longer one repeats its last
/// full week (the same rule as Couch to 5K).
final class ProtocolPlanGenerator: PlanGeneratorV3 {
    override func buildWeek(week: Int) {
        guard let plan = config.writtenProtocol else { return }
        let order = plan.order(repeating: config.repeatedWeeks)
        let offset = max(0, order.count - actualWeeksToGenerate)
        let index = order[min(week + offset, order.count - 1)]
        workoutsByWeek[week] = plan.workouts(week: index).prefix(config.trainingDays.count).map { ("protocol", $0) }
    }
}

extension FixedProtocol {
    /// The 1.16 versions, for new plans: the same length, smaller steps.
    static let couchTo5K116 = FixedProtocol(key: "couch_to_5k_116", idBase: 73_000, weeks: [
        week(.runWalk(reps: 8, run: 60, walk: 90)),
        [.runWalk(reps: 6, run: 90, walk: 120), .runWalk(reps: 6, run: 90, walk: 120), .runWalk(reps: 7, run: 90, walk: 120)],
        [.runWalk(reps: 5, run: 120, walk: 90), .runWalk(reps: 6, run: 120, walk: 90), .runWalk(reps: 4, run: 180, walk: 120)],
        [.runWalk(reps: 4, run: 180, walk: 90), .runWalk(reps: 5, run: 180, walk: 90), .runWalk(reps: 4, run: 240, walk: 120)],
        [.runWalk(reps: 4, run: 240, walk: 90), .runWalk(reps: 3, run: 300, walk: 120), .runWalk(reps: 3, run: 360, walk: 120)],
        [.runWalk(reps: 3, run: 360, walk: 90), .runWalk(reps: 2, run: 480, walk: 120), .runWalk(reps: 2, run: 600, walk: 150)],
        [.runWalk(reps: 2, run: 600, walk: 90), .runWalk(reps: 2, run: 720, walk: 120), .run(minutes: 16)],
        [.run(minutes: 20), .runWalk(reps: 2, run: 600, walk: 60), .run(minutes: 23)],
        [.run(minutes: 26), .run(minutes: 20), .run(minutes: 30)],
    ])

    static let walkToRun116 = FixedProtocol(key: "walk_to_run_116", idBase: 74_000, weeks: [
        week(.runWalk(reps: 6, run: 30, walk: 150)),
        week(.runWalk(reps: 8, run: 30, walk: 120)),
        week(.runWalk(reps: 10, run: 30, walk: 90)),
        week(.runWalk(reps: 8, run: 45, walk: 120)),
        week(.runWalk(reps: 7, run: 60, walk: 120)),
        week(.runWalk(reps: 8, run: 60, walk: 90)),
    ])

    static let returnToRunning116 = FixedProtocol(key: "return_to_running_116", idBase: 75_000, weeks: [
        [.runWalk(reps: 5, run: 120, walk: 60), .runWalk(reps: 6, run: 120, walk: 60), .runWalk(reps: 5, run: 180, walk: 60)],
        [.runWalk(reps: 4, run: 240, walk: 60), .runWalk(reps: 3, run: 360, walk: 60), .runWalk(reps: 2, run: 540, walk: 60)],
        [.run(minutes: 15), .run(minutes: 20), .run(minutes: 24)],
        [.run(minutes: 24), .run(minutes: 26), .run(minutes: 30)],
    ])
}

extension PlanConfiguration {
    /// The protocol this plan follows: the 1.16 version with the new planner, else its own.
    var writtenProtocol: FixedProtocol? {
        guard planner == .curve else { return fixedProtocol }
        if isCouchTo5K { return .couchTo5K116 }
        switch fixedProtocol?.key {
        case "walk_to_run": return .walkToRun116
        case "return_to_running": return .returnToRunning116
        default: return fixedProtocol
        }
    }

    public static var walkToRun: PlanConfiguration { fixed(.walkToRun, distance: 0) }
    public static var fiveToTenK: PlanConfiguration { fixed(.fiveToTenK, distance: 10000) }
    public static var returnToRunning: PlanConfiguration { fixed(.returnToRunning, distance: 0) }

    /// A protocol carries its own progression: one phase, three days, no selection. The volume
    /// values only feed shared math the protocol generator ignores (as for Couch to 5K).
    private static func fixed(_ plan: FixedProtocol, distance: Int64) -> PlanConfiguration {
        var config = PlanConfiguration(
            raceDate: Date(), runnerLevel: .beginner, distance: distance,
            basePhaseRatio: 1.0, speedPhaseRatio: 0, peakPhaseRatio: 0, taperPhaseRatio: 0,
            minBasePhaseWeeks: 1, minSpeedPhaseWeeks: 0, minPeakPhaseWeeks: 0, minTaperPhaseWeeks: 0,
            trainingDays: [1, 3, 5], longestWorkoutDay: 5, useSeparateDayForLongRun: false,
            volume: VolumeProfile(weeklyLoadIncreasePercent: 5...10, phaseFinishDeloadPercent: 10...12, taperDeloadPercent: 20,
                                  initialWeeklyDuration: 90, initialLongRunDuration: 20...30, maxLongRunMinutes: 60,
                                  longRunProgression: nil, baseLoad: 3000))
        config.fixedProtocol = plan
        return config
    }
}
