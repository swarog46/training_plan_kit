//
//  RunLimits.swift
//  TrainingPlanKit
//
//  The most time a runner has for one run, on weekdays and at the weekend. A plan with limits is
//  the same plan with its sessions refitted: shorter warm-ups first, then fewer reps.
//

import Foundation

public struct RunLimits: Codable, Equatable {
    /// Minutes, Monday to Friday and Saturday to Sunday. nil = no limit.
    public let weekday: Int?
    public let weekend: Int?

    /// In steps of five minutes, never under half an hour.
    public init(weekday: Int?, weekend: Int?) {
        func tidy(_ minutes: Int?) -> Int? { minutes.map { max(30, $0 / 5 * 5) } }
        self.weekday = tidy(weekday)
        self.weekend = tidy(weekend)
    }

    /// The limit on a weekday, 0 = Sunday as in `trainingDays`.
    func minutes(onDay day: Int) -> Int? { day % 7 == 0 || day % 7 == 6 ? weekend : weekday }
}

public extension PlanConfiguration {
    /// Race plans of the 1.16 planner up to the half. A marathon needs its long runs, and a Pro
    /// plan its goal's training.
    var offersRunLimits: Bool {
        planner == .curve && distance > 0 && distance < 25000 && !isVO2Max && !isCouchTo5K
            && fixedProtocol == nil && runnerLevel != .competitive
    }
}

public extension PlanConfiguration {
    /// Too little time for long runs to say how a race of 15K or more will end: finish comfortably,
    /// with no time predicted.
    var predictsNoFinish: Bool {
        guard let limits = runLimits, offersRunLimits, distance >= 15000 else { return false }
        return limits.minutes(onDay: longestWorkoutDay).map { $0 < 60 } ?? false
    }

    /// The share of the plan's usual gains to expect: its running left, or none where no finish is predicted.
    func gainsKept(startDate: Date, raceDate: Date) -> Double {
        predictsNoFinish ? 0 : trainingKept(startDate: startDate, raceDate: raceDate, from: [])
    }

    /// The share of the plan's running left within the runner's limits, 1 without any: what
    /// `PlanGain` expects from it.
    func trainingKept(startDate: Date, raceDate: Date, from catalog: [Workout]) -> Double {
        guard runLimits != nil, offersRunLimits else { return 1 }
        func minutes(_ config: PlanConfiguration) -> Int {
            createMarathonPlanV3(startDate: startDate, raceDate: raceDate, from: catalog, planId: UUID(), config: config)
                .reduce(0) { $0 + ($1.workout.type == .race ? 0 : $1.workout.minutes) }
        }
        var full = self
        full.runLimits = nil
        return min(1, Double(minutes(self)) / Double(max(1, minutes(full))))
    }
}

extension RunLimits {
    /// The plan's runs inside the limits. Recovery and taper weeks stay lighter than the weeks
    /// around them, and easy runs with room to spare take back some of the minutes cut.
    func fitted(_ events: [WorkoutEvent]) -> [WorkoutEvent] {
        var out = events
        func limit(_ i: Int) -> Int? { minutes(onDay: Calendar.current.component(.weekday, from: out[i].date) - 1) }
        let runs = out.indices.filter { out[$0].workout.type != .race }
        guard runs.contains(where: { i in limit(i).map { out[i].workout.minutes > $0 } ?? false }) else { return events }
        let longest = runs.filter { out[$0].workout.subtype.isLongRun }.map { out[$0].workout.minutes }.max() ?? 0

        let weeks = Dictionary(grouping: runs, by: { out[$0].planWeekIndex }).sorted { $0.key < $1.key }
        let raceWeek = events.contains { $0.workout.type == .race } ? weeks.last?.key : nil
        var fullest = 0
        for (number, week) in weeks {
            // A lighter week: a recovery week, or the plan's own step down before race week.
            let total = week.reduce(0) { $0 + out[$1].workout.minutes }
            let easing = number != raceWeek && (week.contains { out[$0].isDeloadWeek || out[$0].isTaperWeek } || Double(total) < Double(fullest) * 0.88)
            fullest = max(fullest, total)
            var cut = 0
            for i in week {
                guard var most = limit(i) else { continue }
                let w = out[i].workout, before = w.minutes
                if easing, w.subtype.isLongRun, longest > most {
                    // As much lighter than the longest run as the plan has it, up to a quarter.
                    let share = max(0.75, min(0.9, Double(before) / Double(longest)))
                    most = max(25, Int(Double(most) * share / 5) * 5)
                } else if easing, w.subtype.qualityRank == nil {
                    most = max(25, Int(Double(most) * 0.85 / 5) * 5)
                }
                out[i].workout = w.fitted(to: most)
                cut += before - out[i].workout.minutes
            }
            guard !easing, number != raceWeek, cut >= 5 else { continue }
            let long = week.filter { out[$0].workout.subtype.isLongRun }.map { out[$0].workout.minutes }.max() ?? 60
            for i in week.sorted(by: { out[$0].workout.minutes < out[$1].workout.minutes }) where out[i].workout.subtype == .easy && cut >= 5 {
                let w = out[i].workout
                // Never into a second long run, nor by more than a third.
                let room = min(limit(i) ?? .max, long >= 50 ? long - 10 : long, w.minutes * 4 / 3) / 5 * 5 - w.minutes
                let more = min(room, cut / 5 * 5)
                guard more >= 5 else { continue }
                out[i].workout = w.lasting(w.minutes + more)
                cut -= more
            }
        }
        return out
    }
}

private extension Workout {
    /// One easy stretch, this many minutes.
    func lasting(_ minutes: Int) -> Workout {
        guard let only = intervals.first, intervals.count == 1 else { return self }
        return with(intervals: [only.lasting(Double(minutes * 60))], key: "\(key).\(minutes)min")
    }

    /// The session in `limit` minutes. The opening and the cool-down give way first (to 8 and 5
    /// minutes), then the reps, the longest first; what is left over goes back to the opening.
    func fitted(to limit: Int) -> Workout {
        guard minutes > limit || duration > Int64(limit * 60) else { return self }
        if intervals.count == 1 {
            return subtype == .mediumLong && limit < 80 ? easyRun(limit) : lasting(limit)
        }
        let goal = Double(limit * 60), isLong = subtype.isLongRun
        var steps = intervals
        guard let end = steps.indices.last else { return self }
        let least = (first: isLong ? 600.0 : 480.0, last: 300.0)
        func total() -> Double { steps.reduce(0) { $0 + $1.duration } }
        /// The efforts between the opening and the end.
        func efforts() -> [Int] {
            steps.indices.dropFirst().dropLast().filter { steps[$0].type == .work && (steps[$0].zone ?? 0) >= 3 }
        }
        let opening = steps[0].duration, cooling = steps[end].duration
        // The least the session can take, with the opening and the end at their shortest.
        func shortest() -> Double {
            total() - steps[0].duration - steps[steps.count - 1].duration + min(opening, least.first) + min(cooling, least.last)
        }
        // A long run stays at least half easy.
        func tooMuch() -> Bool {
            shortest() > goal || isLong && efforts().reduce(0) { $0 + steps[$1].duration } > goal / 2
        }
        if tooMuch(), let fewer = asManyReps(as: { steps = $0; return !tooMuch() }, of: steps, efforts()) { steps = fewer }
        // Reps of different lengths: the longest gives way first.
        while tooMuch() {
            let fast = efforts()
            guard let longest = fast.map({ steps[$0].duration }).max() else { break }
            let alike = fast.filter { steps[$0].duration == longest }
            if alike.count > 2 || longest <= 300 && fast.count > 2 {
                steps = Self.without(alike.last!, in: steps)
            } else if longest > 300 {
                for i in alike { steps[i] = steps[i].lasting(longest - 60) }
            } else { break }
        }
        guard !tooMuch() else { return easyRun(limit) }
        let close = min(cooling, max(least.last, min(cooling, goal - (total() - steps[0].duration - steps[steps.count - 1].duration) - min(opening, least.first))))
        steps[steps.count - 1] = steps[steps.count - 1].lasting(close)
        steps[0] = steps[0].lasting(goal - (total() - steps[0].duration))
        return with(intervals: steps, title: retitled(efforts().map { Int(steps[$0].duration) }), key: "\(key).max\(limit)")
    }

    /// Even reps: of the fewer or shorter ones that fit, those with the most running, and of
    /// two such the longer. Reps under five minutes keep their length. nil when none fit.
    private func asManyReps(as fits: ([WorkoutInterval]) -> Bool, of steps: [WorkoutInterval], _ efforts: [Int]) -> [WorkoutInterval]? {
        guard let first = efforts.first, efforts.allSatisfy({ steps[$0].duration == steps[first].duration }) else { return nil }
        let length = steps[first].duration
        var best: (work: Double, steps: [WorkoutInterval])?
        var fewer = steps, left = efforts
        while true {
            var seconds = length
            while seconds >= min(length, 300) {
                let tried = fewer.enumerated().map { left.contains($0.offset) ? $0.element.lasting(seconds) : $0.element }
                let work = seconds * Double(left.count)
                if work > best?.work ?? 0, fits(tried) { best = (work, tried) }
                if length < 360 { break }
                seconds -= 60
            }
            guard left.count > min(2, efforts.count), let last = left.popLast() else { break }
            fewer = Self.without(last, in: fewer)
        }
        _ = fits(best?.steps ?? steps)
        return best?.steps
    }

    /// The steps less one rep, with the easy minutes before it (after it, for the first).
    private static func without(_ rep: Int, in steps: [WorkoutInterval]) -> [WorkoutInterval] {
        var out = steps
        out.removeSubrange(rep > 1 ? rep - 1...rep : rep...rep + 1)
        return out
    }

    /// The title with its reps as they are now: "(3 x 8min)", "(6 x 60s)", "(24min @ HMP)".
    private func retitled(_ seconds: [Int]) -> String {
        guard let open = title.range(of: " ("), !seconds.isEmpty, subtype != .strides else { return title }
        let name = title[..<open.lowerBound], detail = title[open.upperBound...]
        func group(_ s: [Int], _ sign: String, inSeconds: Bool) -> String {
            let each = inSeconds ? "\(s[0])s" : "\(s[0] / 60)min"
            return s.count == 1 ? each : "\(s.count) \(sign) \(each)"
        }
        if let at = detail.range(of: "min @ ") { return "\(name) (\(seconds.reduce(0, +) / 60)min @ \(detail[at.upperBound...])" }
        if name == "Pyramid" { return "\(name) (\(seconds.map { "\($0 / 60)" }.joined(separator: "-")) min)" }
        if detail.contains(" + 4 x 1min"), seconds.contains(where: { $0 > 60 }), seconds.contains(60) {
            return "\(name) (\(group(seconds.filter { $0 > 60 }, "x", inSeconds: false)) + \(group(seconds.filter { $0 == 60 }, "x", inSeconds: false)))"
        }
        return "\(name) (\(group(seconds, detail.contains("×") ? "×" : "x", inSeconds: detail.hasSuffix("s)"))))"
    }
}

private extension WorkoutInterval {
    func lasting(_ seconds: Double) -> WorkoutInterval {
        WorkoutInterval(id: id, type: type, duration: seconds, distance: distance, targetType: targetType, target: target)
    }
}

extension Workout {
    /// An easy run instead, still a 1.16 plan's (the key's prefix sets how it is paced).
    func easyRun(_ minutes: Int) -> Workout {
        let run = asEasyRun
        return run.with(intervals: [run.intervals[0].lasting(Double(minutes * 60))], key: "p116.easy.\(minutes)min.\(key)")
    }
}
