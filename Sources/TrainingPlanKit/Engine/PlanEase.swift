//
//  PlanEase.swift
//  TrainingPlanKit
//
//  Making a plan easier: slower paces, or gentler weeks. Both work on any plan's sessions as
//  they stand (race, Pro, maintenance, VO2, run/walk, multi-race), so neither needs the plan
//  to be one that can be regenerated.
//

import Foundation

public enum PlanEase {
    /// Every pace from `first` on moved by `seconds` per km: more is slower, less is faster.
    /// Heart-rate targets, walking, races already run and finished runs stay as they are.
    public static func paces(_ events: [WorkoutEvent], by seconds: Int, from first: Date) -> [WorkoutEvent] {
        guard seconds != 0 else { return events }
        return events.map { event in
            guard event.date >= first, !event.isCompleted else { return event }
            var out = event
            out.workout = event.workout.with(intervals: event.workout.intervals.map { interval in
                switch interval.target {
                case .paceTarget(let base, let relative):
                    let moved = max(120, base + seconds)
                    let pace = max(120, Double(base) * relative + Double(seconds))
                    return interval.with(target: .paceTarget(basePace: moved, relative: abs(relative - 1) < 0.001 ? 1 : pace / Double(moved)))
                case .secondsRange(let low, let high) where low >= 120:
                    return interval.with(target: .secondsRange(min: max(120, low + Double(seconds)), max: max(120, high + Double(seconds))))
                default:
                    return interval
                }
            })
            return out
        }
    }

    /// The runs from `first` on made gentler: one hard session a week (two for Pro) with fewer
    /// reps, shorter easy and long runs, walk breaks in run/walk plans. The last seven days of a
    /// plan that ends in a goal stay as written. Once per plan: easing twice eases twice.
    public static func gentler(_ events: [WorkoutEvent], level: RunnerLevel, from first: Date) -> [WorkoutEvent] {
        let cal = Calendar.current
        let start = cal.startOfDay(for: first)
        func monday(_ date: Date) -> Date {
            cal.startOfDay(for: cal.date(byAdding: .day, value: -((cal.component(.weekday, from: date) + 5) % 7), to: date) ?? date)
        }
        let goals = events.filter { $0.workout.type == .race }.map(\.date)
            + (events.contains { $0.workout.isRunWalkPlan } ? [events.map(\.date).max()].compactMap { $0 } : [])
        func nearGoal(_ date: Date) -> Bool {
            goals.contains { (0..<7).contains(cal.dateComponents([.day], from: cal.startOfDay(for: date), to: cal.startOfDay(for: $0)).day ?? -1) }
        }
        var out = events
        for week in Dictionary(grouping: events.indices, by: { monday(events[$0].date) }).values {
            let left = week.sorted { events[$0].date < events[$1].date }.filter {
                let event = events[$0]
                return event.date >= start && !event.isCompleted && !event.isCancelled && event.workout.type != .race && !nearGoal(event.date)
            }
            for (index, workout) in zip(left, gentler(week: left.map { events[$0].workout }, level: level)) { out[index].workout = workout }
        }
        return out
    }

    /// One week's sessions made gentler, in the order given.
    static func gentler(week: [Workout], level: RunnerLevel) -> [Workout] {
        let sessions = WeekSessions(sessions: week.map { ("", $0) })
        let hard = sessions.qualityByImportance.filter { !week[$0].subtype.isLongRun && !week[$0].isRunWalkPlan }
        let dropped = Set(hard.dropLast(level == .competitive ? 2 : 1))
        return week.indices.map { index in
            let workout = week[index]
            if workout.isRunWalkPlan { return workout.withWalkBreaks }
            if dropped.contains(index) { return workout.asEasyRun }
            if hard.contains(index) {
                let eased = workout.withFewerReps
                return eased.duration < 1200 ? rescaledV3(eased, toSeconds: 1200) : eased
            }
            // A tenth shorter like the plain long runs: left whole, it would tower over the weeks around it.
            if workout.subtype.isLongRun, workout.intervals.count > 1 { return workout.withLessRacePace.shorter }
            return workout.shorter
        }
    }
}

extension WorkoutInterval {
    func with(target: TargetRange? = nil, seconds: Double? = nil, id: Int64? = nil) -> WorkoutInterval {
        WorkoutInterval(id: id ?? self.id, type: type, duration: seconds ?? duration, distance: distance,
                        targetType: targetType, target: target ?? self.target)
    }
}

extension Workout {
    /// A session of a plan for new or returning runners, run and walked by the clock.
    var isRunWalkPlan: Bool {
        ["couch_to_5k", "c25k", "walk_to_run", "five_to_ten_k", "return_to_running"].contains { key.hasPrefix($0) }
    }

    /// The same session with other steps; its times and load follow them.
    func with(intervals steps: [WorkoutInterval], title: String? = nil, key: String? = nil) -> Workout {
        let total = steps.reduce(0) { $0 + $1.duration }
        let work = steps.filter { $0.type == .work }.reduce(0) { $0 + $1.duration }
        let rest = steps.filter { $0.type == .recovery || $0.type == .rest }.reduce(0) { $0 + $1.duration }
        let share = duration > 0 ? total / Double(duration) : 1
        let changed = key != nil && key != self.key
        return Workout(id: changed ? Workout.easedId("\(key!)#\(id)") : id, title: title ?? self.title, type: type, subtype: subtype,
                       trainingType: trainingType, targetType: targetType,
                       duration: changed ? Int64(total.rounded()) : duration, distance: distance, key: key ?? self.key,
                       trainingLoad: changed ? Int64((Double(trainingLoad) * share).rounded()) : trainingLoad,
                       intervals: steps, workRestRatio: changed ? (rest > 0 ? work / rest : 1) : workRestRatio,
                       workDuration: changed ? Int64(work.rounded()) : workDuration,
                       restDuration: changed ? Int64(rest.rounded()) : restDuration,
                       workDistance: workDistance, restDistance: restDistance)
    }

    private static func easedId(_ key: String) -> Int64 {
        var hash: UInt64 = 14695981039346656037
        for byte in key.utf8 { hash = (hash ^ UInt64(byte)) &* 1099511628211 }
        return 10_000_000 + Int64(hash % 8_000_000)
    }

    /// A tenth shorter, in five-minute steps.
    var shorter: Workout {
        let minutes = Int((Double(duration) / 60 * 0.9 / 5).rounded()) * 5
        return minutes >= 20 && minutes * 60 < Int(duration) ? rescaledV3(self, toSeconds: Int64(minutes * 60)) : self
    }

    /// What an easy run made of this session aims for: the opening's target. A 1.16 warm-up has
    /// none, so there it is the zone of the plan's other easy runs (the pacing goes by it too).
    var easyTarget: (type: TargetType, range: TargetRange)? {
        guard let first = intervals.first else { return nil }
        if key.hasPrefix("p116."), case .noRange = first.target { return (.heartRate, .heartRateZone(zone: 2)) }
        return (first.targetType, first.target)
    }

    /// An easy run in place of a hard session, at an easy pace.
    var asEasyRun: Workout {
        guard let easy = easyTarget else { return self }
        let minutes = max(20, min(45, Int((Double(duration) / 60 * 0.9 / 5).rounded()) * 5))
        let run = WorkoutInterval(id: 0, type: .work, duration: Double(minutes * 60), distance: 0, targetType: easy.type, target: easy.range)
        // A 1.16 plan's run keeps its prefix: that is what paces it like the easy runs around it.
        let key = (self.key.hasPrefix("p116.") ? "p116." : "") + "eased.easy.\(minutes).\(self.key)"
        return Workout(id: Workout.easedId("\(key)#\(id)"), title: "Easy Run", type: .easyRun, subtype: .easy, trainingType: trainingType,
                       targetType: targetType, duration: Int64(minutes * 60), distance: 0, key: key,
                       trainingLoad: min(trainingLoad, Int64(minutes * 72)), intervals: [run],
                       workRestRatio: 1, workDuration: Int64(minutes * 60), restDuration: 0, workDistance: 0, restDistance: 0)
    }

    /// A quarter of the reps fewer; one or two long reps a fifth shorter.
    var withFewerReps: Workout {
        let reps = intervals.indices.filter { intervals[$0].type == .work }
        if reps.count >= 3 {
            let kept = reps.count - max(1, reps.count / 4)
            let steps = Array(intervals[...reps[kept - 1]]) + Array(intervals[(reps.last! + 1)...])
            return with(intervals: steps, title: title.replacingReps(reps.count, by: kept), key: key + "-eased")
        }
        guard !reps.isEmpty else { return shorter }
        var name = title
        let steps = intervals.map { step -> WorkoutInterval in
            guard step.type == .work, step.duration >= 300 else { return step }
            let minutes = max(4, (step.duration * 0.8 / 60).rounded())
            name = name.replacingOccurrences(of: "\(Int(step.duration / 60))min", with: "\(Int(minutes))min")
            return step.with(seconds: minutes * 60)
        }
        return with(intervals: steps, title: name, key: key + "-eased")
    }

    /// A long run with its last fast block run easy.
    var withLessRacePace: Workout {
        func effort(_ target: TargetRange) -> Double? {
            switch target {
            case .heartRateZone(let zone): return Double(-zone)
            case .paceTarget(let base, let relative): return Double(base) * relative
            case .secondsRange(let low, _): return low
            case .noRange: return nil
            }
        }
        guard let first = intervals.first, let easy = effort(first.target) else { return self }
        let fast = intervals.indices.filter { intervals[$0].type == .work && (effort(intervals[$0].target) ?? easy) < easy - abs(easy) * 0.03 }
        guard fast.count >= 2, let last = fast.last else { return self }
        var steps = intervals
        steps[last] = steps[last].with(target: first.target)
        let minutes = { (which: [Int]) in Int(which.reduce(0.0) { $0 + self.intervals[$1].duration } / 60) }
        let name = title.replacingOccurrences(of: "(\(minutes(fast))min", with: "(\(minutes(Array(fast.dropLast())))min")
        return with(intervals: steps, title: name, key: key + "-eased")
    }

    /// Longer walks between the runs; a run of ten minutes or more in parts with a walk between.
    var withWalkBreaks: Workout {
        let runs = intervals.filter { $0.type == .work }
        if runs.count == 1, let at = intervals.firstIndex(where: { $0.type == .work }), runs[0].duration >= 600 {
            let parts = max(2, Int(runs[0].duration / 600))
            let length = (runs[0].duration / Double(parts) / 60).rounded(.down) * 60
            let walk = intervals.last { $0.target == .noRange(noValue: true) }
            var steps = Array(intervals[..<at])
            for part in 0..<parts {
                steps.append(runs[0].with(seconds: length))
                if part < parts - 1 {
                    steps.append(WorkoutInterval(id: 0, type: .rest, duration: 60, distance: 0, targetType: walk?.targetType ?? .noTarget,
                                                 target: .noRange(noValue: true)))
                }
            }
            steps += intervals[(at + 1)...]
            steps = steps.enumerated().map { $1.with(id: Int64($0)) }
            return with(intervals: steps, title: "Run/Walk (\(parts) x \(Int(length / 60))min)", key: key + "-eased")
        }
        guard runs.count > 1 else { return self }
        return with(intervals: intervals.map { $0.type == .rest || $0.type == .recovery ? $0.with(seconds: $0.duration + 30) : $0 },
                    key: key + "-eased")
    }
}

private extension String {
    /// "Intervals (5 x 3min)" with another count.
    func replacingReps(_ count: Int, by new: Int) -> String {
        for mark in [" x ", " × ", "x", "×"] where contains("(\(count)\(mark)") {
            return replacingOccurrences(of: "(\(count)\(mark)", with: "(\(new)\(mark)")
        }
        return self
    }
}

extension PlanGeneratorV3 {
    /// The plan at its gentler setting (`PlanConfiguration.isGentler`).
    func eased(_ plan: WeekPlan) -> WeekPlan {
        guard config.isGentler, let last = plan.keys.max() else { return plan }
        let endsInAGoal = config.writtenProtocol != nil || config.isCouchTo5K || config.distance > 0 && !config.isVO2Max
        var out = plan
        for (week, sessions) in plan where !(endsInAGoal && week == last) {
            let workouts = PlanEase.gentler(week: sessions.map(\.workout), level: config.runnerLevel)
            out[week] = zip(sessions, workouts).map { session, workout in
                (workout.subtype == .easy && session.workout.subtype != .easy ? "easy" : session.type, workout)
            }
        }
        return out
    }
}
