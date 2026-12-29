//
//  PlanRebuild.swift
//  TrainingPlanKit
//
//  A plan after a lot of missed runs: what was lost, and the rest of the plan built again for
//  the time left. The weeks back climb from what the runner really ran, easy runs first. A race
//  keeps its date; a plan without one, or a run/walk plan, is picked up where it stopped and ends later.
//

import Foundation

public enum PlanRebuild {
    public enum Advice: Equatable {
        /// A few missed runs: carry on.
        case keep
        /// About a week lost: the same plan, with a softer way back in.
        case easeBack
        /// Too much lost for the plan to fit: the rest is built again.
        case rebuild
    }

    public struct Report: Equatable {
        public let advice: Advice
        /// Runs missed, and runs planned, in the last four weeks.
        public let missed: Int, planned: Int
        /// Days since the last run, or since the plan began.
        public let gapDays: Int
        /// Days (0 = Sunday) to train on from here, when the runner keeps missing runs every
        /// week; nil when the usual days fit.
        public let fewerDays: [Int]?
    }

    public struct Result {
        /// The whole plan: everything before the cut as it was, then the rest, not yet paced.
        public let events: [WorkoutEvent]
        /// The plan's last day; later than before only for a plan without a race or a run/walk plan.
        public let endDate: Date
        /// Longest run still ahead in minutes, before and after.
        public let longestBefore: Int, longestAfter: Int
        /// The way back leaves too little time for the race's long runs: offer a later race, or
        /// finishing as the goal.
        public let isShortOfTime: Bool
    }

    // MARK: - What was lost

    public static func report(_ events: [WorkoutEvent], config: PlanConfiguration, today: Date) -> Report {
        let cal = Calendar.current, today = cal.startOfDay(for: today)
        let runs = events.filter { $0.date < today && !$0.isCancelled && $0.workout.type != .race }
        let start = events.map(\.date).min() ?? today
        let gap = days(events.filter { $0.isCompleted && $0.date < today }.map(\.date).max() ?? min(start, today), today)
        let recent = runs.filter { days($0.date, today) <= 28 }
        let missed = recent.filter { !$0.isCompleted }
        let share = recent.isEmpty ? 0 : Double(missed.count) / Double(recent.count)
        let spread = Set(missed.map { (days($0.date, today) - 1) / 7 }).count

        let advice: Advice
        if gap >= 14 && !missed.isEmpty || missed.count >= 5 && share >= 0.5 && spread >= 2 { advice = .rebuild }
        else if gap >= 8 && !missed.isEmpty || missed.count >= 4 && share >= 0.4 { advice = .easeBack }
        else { advice = .keep }

        // A habit, not a break: runs done in most weeks, but a run or more short every week.
        var fewer: [Int]?
        let all = config.trainingDays.count, done = recent.filter(\.isCompleted)
        let weeksRun = Set(done.map { (days($0.date, today) - 1) / 7 }).count
        // Short in three weeks of four, not one lapse after full weeks.
        let weeksShort = Set(missed.map { (days($0.date, today) - 1) / 7 }).count
        if advice != .keep, config.writtenProtocol == nil, all > 2, gap < 14, weeksRun >= 3, weeksShort >= 3,
           Double(done.count) / 4 <= Double(all) - 0.75 {
            let count = Dictionary(grouping: done) { cal.component(.weekday, from: $0.date) - 1 }.mapValues(\.count)
            let kept = config.trainingDays.filter { $0 % 7 != config.longestWorkoutDay % 7 }
                .sorted { (count[$0 % 7] ?? 0, -$0) > (count[$1 % 7] ?? 0, -$1) }.prefix(all - 2)
            fewer = (kept + config.trainingDays.filter { $0 % 7 == config.longestWorkoutDay % 7 }).sorted()
        }
        return Report(advice: advice, missed: missed.count, planned: recent.count, gapDays: gap, fewerDays: fewer)
    }

    // MARK: - The rest of the plan

    /// The plan from `cut` on, made again. `config` is the plan's own, with other training days
    /// when the runner chose to run less often. `keepingStructure`: the plan's own weeks (already
    /// paced, say) with only the way back in, never a new, shorter plan.
    public static func rebuilt(_ events: [WorkoutEvent], config: PlanConfiguration, from cut: Date,
                               catalog: [Workout], planId: UUID, keepingStructure: Bool = false) -> Result {
        let cal = Calendar.current, cut = cal.startOfDay(for: cut)
        let all = events.sorted { $0.date < $1.date }
        let past = all.filter { $0.date < cut || $0.isCompleted }, future = all.filter { $0.date >= cut && !$0.isCompleted }
        let end = cal.startOfDay(for: all.last?.date ?? cut)
        let races = future.filter { $0.workout.type == .race }
        let report = report(all, config: config, today: cut)
        let weeksLeft = max(0, days(cut, end)) / 7 + 1

        func longest(_ e: [WorkoutEvent]) -> Int { e.filter { $0.workout.type != .race }.map(\.workout.minutes).max() ?? 0 }
        var rest = future
        // Other days than the plan's (the runner chose fewer): the rest is built on them, whatever the advice.
        let sameDays = Set(future.map { cal.component(.weekday, from: $0.date) }).count <= config.trainingDays.count + 1
            && Set(future.filter { $0.workout.type != .race }.map { cal.component(.weekday, from: $0.date) - 1 }).isSubset(of: Set(config.trainingDays.map { $0 % 7 }))
        if !keepingStructure, let race = races.last, config.writtenProtocol == nil, !config.isCouchTo5K, races.count == 1, weeksLeft > 3,
           report.advice == .rebuild || report.advice == .easeBack && !sameDays {
            // A new, shorter plan to the same race.
            let fresh = createMarathonPlanV3(startDate: cut, raceDate: cal.startOfDay(for: race.date), from: catalog, planId: planId, config: config)
            let shorter = fresh.filter { $0.workout.type != .race && $0.date >= cut && days($0.date, race.date) > 0 } + [race]
            // Unless the old plan's own weeks, with the same way back in, reach longer runs.
            let back = { comeback($0, past: past, cut: cut, gapDays: report.gapDays, advice: .rebuild) }
            if !sameDays || Double(longest(back(shorter))) >= 0.9 * Double(longest(back(future))) { rest = shorter }
        } else if races.isEmpty || config.writtenProtocol != nil || config.isCouchTo5K, report.advice == .rebuild {
            rest = resumed(all, cut: cut, planId: planId)
            if !config.isVO2Max, config.writtenProtocol == nil, !config.isCouchTo5K { rest = rest.filter { $0.date <= end } }
        }
        rest = comeback(rest, past: past, cut: cut, gapDays: report.gapDays, advice: report.advice)
        rest = PlanBreak.keepingDaysOff(rest, from: future)

        let usual = longest(all)
        let out = (past + rest).sorted { $0.date < $1.date }
        let onTrack = max(longest(rest), longest(past.filter { $0.isCompleted && days($0.date, cut) <= 42 }))
        return Result(events: out, endDate: max(end, cal.startOfDay(for: rest.last?.date ?? end)),
                      longestBefore: longest(future), longestAfter: longest(rest),
                      isShortOfTime: !races.isEmpty && Double(config.distance) >= 15000 && Double(onTrack) < 0.75 * Double(usual))
    }

    /// The plan from the last week that was mostly run, a week or two back after a long break,
    /// on the weeks from `cut`.
    private static func resumed(_ events: [WorkoutEvent], cut: Date, planId: UUID) -> [WorkoutEvent] {
        let cal = Calendar.current
        guard let first = events.first?.date else { return [] }
        let origin = monday(first)
        let weeks = Dictionary(grouping: events) { days(origin, $0.date) / 7 }
        let last = weeks.keys.max() ?? 0
        let run = weeks.filter { week, e in
            let left = e.filter { !$0.isCancelled }
            return !left.isEmpty && left.filter(\.isCompleted).count * 3 >= left.count * 2
        }.keys.max()
        let gap = days(events.filter(\.isCompleted).map(\.date).max() ?? cut, cut)
        let back = gap >= 42 ? 3 : gap >= 28 ? 2 : gap >= 14 ? 1 : 0
        // Never further on than where the calendar is.
        let from = min(max(0, (run.map { $0 + 1 } ?? 0) - back), max(0, days(origin, cut) / 7))

        // The first week back is the one `cut` is in when most of it is left, else the next.
        let thisMonday = monday(cut)
        let startMonday = days(thisMonday, cut) <= 1 ? thisMonday : cal.date(byAdding: .day, value: 7, to: thisMonday)!
        var out: [WorkoutEvent] = []
        for (slot, week) in (from...max(from, last)).enumerated() {
            for event in (weeks[week] ?? []).sorted(by: { $0.date < $1.date }) {
                let day = cal.date(byAdding: .day, value: slot * 7 + days(origin, event.date) % 7, to: startMonday)!
                guard day >= cut else { continue }
                if event.workout.type == .race { var race = event; race.date = day; out.append(race); continue }
                var copy = WorkoutEvent(workout: event.workout, planId: planId, date: day)
                copy.isDeloadWeek = event.isDeloadWeek; copy.isTaperWeek = event.isTaperWeek; copy.planWeekIndex = days(origin, day) / 7
                out.append(copy)
            }
        }
        return out
    }

    /// The way back in: easy running first, then weeks and long runs that grow by at most 15%
    /// from what was really run. Races, run/walk plans and their last week are left alone.
    private static func comeback(_ events: [WorkoutEvent], past: [WorkoutEvent], cut: Date, gapDays: Int, advice: Advice) -> [WorkoutEvent] {
        guard advice != .keep else { return events }
        // Half the running and a week of easy runs after a month off; nothing lost after a few days.
        let level = gapDays >= 42 ? 0.5 : gapDays >= 28 ? 0.6 : gapDays >= 21 ? 0.7 : gapDays >= 14 ? 0.8 : gapDays >= 8 ? 0.9 : 1.0
        let easyWeeks = gapDays >= 35 ? 3 : gapDays >= 21 ? 2 : gapDays >= 10 ? 1 : 0
        let done = past.filter { $0.isCompleted && $0.workout.type != .race }
        let lastRun = done.map(\.date).max()
        let longest = done.filter { run in lastRun.map { days(run.date, $0) <= 28 } ?? false }
            .map { Double($0.workout.minutes) }.max()
        // What the runner was doing: their best full week in the month before the last run, not an
        // average already pulled down by the weeks they were dropping off.
        var bestWeek = 0.0
        if let lastRun {
            for w in 0..<4 {
                let inWeek = done.filter { (w * 7..<w * 7 + 7).contains(days($0.date, lastRun)) }
                let minutes: Double = inWeek.reduce(0.0) { $0 + ($1.actualDuration ?? Double($1.workout.duration)) / 60 }
                bestWeek = max(bestWeek, minutes)
            }
        }
        let base = ComebackRamp.baselineSeconds(past).map { max($0 / 60, bestWeek) }
        let race = events.last { $0.workout.type == .race }?.date

        var out = events
        var dropped = Set<Int>()
        let trainable = events.indices.filter { events[$0].workout.type != .race && !events[$0].isCancelled && !events[$0].workout.isRunWalkPlan }
        let weeks = Dictionary(grouping: trainable.filter { events[$0].date >= cut }, by: { days(cut, events[$0].date) / 7 })
        let planned = weeks.mapValues { $0.reduce(0.0) { $0 + Double(events[$1].workout.duration) / 60 } }
        var given: [Int: Double] = [:]
        for week in weeks.keys.sorted() {
            let indices = weeks[week]!
            let isRaceWeek = { (index: Int) in race.map { days(events[index].date, $0) <= 7 } ?? false }
            let growth = pow(ComebackRamp.weeklyGrowth, Double(week))
            for index in indices {
                var workout = out[index].workout
                if week < easyWeeks, !isRaceWeek(index) { workout = workout.subtype.isLongRun ? workout.asPlainLongRun : workout.subtype.qualityRank != nil ? workout.asEasyRun : workout }
                // Never run: the plan's own first weeks are the start.
                if let longest { workout = workout.cut(to: max(20, longest * level * growth)) }
                out[index].workout = workout
            }
            // What the week was allowed (its target, not the sum of runs cut to five-minute steps,
            // or the losses compound): the next weeks grow from it.
            let asPlanned = indices.reduce(0.0) { $0 + Double(out[$1].workout.duration) / 60 }
            guard let base else { given[week] = asPlanned; continue }
            var limit = base * level * growth
            // Growth from what the way back gave, not from what it allowed: a light week isn't a
            // licence for a jump.
            // (At least ten minutes more: runs come in five-minute steps, which eat 15% of a small week.)
            if let top = given.values.max() { limit = min(limit, max(top * ComebackRamp.weeklyGrowth, top + 10)) }
            // The week before race week is lighter than the biggest week back, even when the way
            // back is still climbing (a short plan has no room for its own taper).
            if let race, week == days(cut, race) / 7 - 1, let top = given.values.max() { limit = min(limit, top * 0.9) }
            // The plan's own recovery and taper weeks stay lighter than the week before them.
            if let before = given[week - 1], let p = planned[week], let q = planned[week - 1], p < q * 0.9, before < q * 0.95 {
                limit = min(limit, before * p / q)
            }
            given[week] = min(limit, asPlanned)
            var kept = indices
            while true {
                let total = kept.reduce(0.0) { $0 + Double(out[$1].workout.duration) / 60 }
                guard total > limit else { break }
                let share = max(0.4, limit / total)
                // The long run keeps its place in the week: cut by less, the other runs by more.
                let long = kept.filter { out[$0].workout.subtype.isLongRun }
                let longPlanned = long.reduce(0.0) { $0 + Double(out[$1].workout.duration) / 60 }
                let longShare = longPlanned > 0 && longPlanned < total ? min(1, share * 1.5) : share
                let otherShare = longShare == share ? share : max(0.3, (total * share - longPlanned * longShare) / (total - longPlanned))
                // Fewer runs rather than token ones: an easy run that would end under 20 minutes goes.
                let easy = kept.filter { !long.contains($0) && out[$0].workout.subtype.qualityRank == nil }
                if kept.count > 3, let shortest = easy.min(by: { out[$0].workout.duration < out[$1].workout.duration }),
                   Double(out[shortest].workout.minutes) * otherShare < 20 {
                    kept.removeAll { $0 == shortest }
                    dropped.insert(shortest)
                    continue
                }
                for index in kept {
                    let cut = long.contains(index) ? longShare : otherShare
                    // To the nearest five minutes (cut(to:) rounds down): the week lands on its target.
                    out[index].workout = out[index].workout.cut(to: max(20, Double(out[index].workout.minutes) * cut + 2.5))
                }
                // A hard session may stay a third over its share; still over, the long run gives too.
                let after = kept.reduce(0.0) { $0 + Double(out[$1].workout.duration) / 60 }
                if after > limit {
                    let excess = after - limit
                    for index in long {
                        let minutes = Double(out[index].workout.minutes)
                        out[index].workout = out[index].workout.cut(to: max(20, minutes - excess / Double(long.count)))
                    }
                }
                break
            }
        }
        out = out.indices.filter { !dropped.contains($0) }.map { out[$0] }
        return out
    }

    private static func days(_ from: Date, _ to: Date) -> Int {
        let cal = Calendar.current
        return cal.dateComponents([.day], from: cal.startOfDay(for: from), to: cal.startOfDay(for: to)).day ?? 0
    }

    private static func monday(_ date: Date) -> Date {
        let cal = Calendar.current
        return cal.date(byAdding: .day, value: -((cal.component(.weekday, from: date) + 5) % 7), to: cal.startOfDay(for: date))!
    }
}

extension Workout {
    /// A long run all at the pace of its opening.
    var asPlainLongRun: Workout {
        guard intervals.count > 1, let easy = easyTarget else { return self }
        let run = WorkoutInterval(id: 0, type: .work, duration: Double(duration), distance: 0, targetType: easy.type, target: easy.range)
        return with(intervals: [run], title: "Long Run", key: "\(key.hasPrefix("p116.") ? "p116." : "")eased.long.\(minutes).\(key)").withSubtype(.steadyLong)
    }

    private func withSubtype(_ subtype: WorkoutSubtype) -> Workout {
        Workout(id: id, title: title, type: type, subtype: subtype, trainingType: trainingType, targetType: targetType, duration: duration,
                distance: distance, key: key, trainingLoad: trainingLoad, intervals: intervals, workRestRatio: workRestRatio,
                workDuration: workDuration, restDuration: restDuration, workDistance: workDistance, restDistance: restDistance)
    }

    /// The session in at most `limit` minutes: fewer reps, then a shorter opening, and an easy
    /// or plain long run when nothing hard fits.
    func cut(to limit: Double) -> Workout {
        let goal = Int(limit / 5) * 5
        guard goal >= 15, minutes > goal else { return self }
        guard intervals.count > 1 else { return rescaledV3(self, toSeconds: Int64(goal * 60)) }
        if subtype.isLongRun { return rescaledV3(asPlainLongRun, toSeconds: Int64(goal * 60)) }
        var out = self
        let curve = key.hasPrefix("p116.")
        for _ in 0..<(curve ? 6 : 3) where out.minutes > goal && out.intervals.filter({ $0.type == .work }).count >= 3 && subtype.qualityRank != nil { out = out.withFewerReps }
        if out.minutes <= goal { return out }
        let opening = (out.intervals.first?.duration ?? 0) + Double(goal * 60) - Double(out.duration)
        if curve, opening >= 480 { return rescaledV3(out, toSeconds: Int64(goal * 60)) }
        // A hard session on the way back stays hard, lighter: two reps or more, eight minutes'
        // warm-up, and up to a third over its share rather than a week without one.
        if curve, subtype.qualityRank != nil, let first = out.intervals.first, first.duration > 480 {
            let trimmed = max(Double(goal * 60), Double(out.duration) - (first.duration - 480))
            if trimmed <= Double(goal * 60) * 4 / 3 { return rescaledV3(out, toSeconds: Int64(trimmed)) }
        }
        return rescaledV3(asEasyRun, toSeconds: Int64(min(goal, asEasyRun.minutes) * 60))
    }
}

extension PlanRebuild {
    /// The rebuilt weeks after their paces are set. No run outgrows the month before it by more
    /// than the growth limit, counted from what was really run (`history`) and the weeks back:
    /// pacing sizes long runs to a distance, and the way back hands over to the plan in a step.
    public static func held(_ paced: [WorkoutEvent], unpaced: [WorkoutEvent], history: [WorkoutEvent]) -> [WorkoutEvent] {
        let cal = Calendar.current
        let planned = Dictionary(unpaced.map { ($0.id, $0.workout.duration) }, uniquingKeysWith: max)
        var done = history.filter { $0.isCompleted && !$0.isCancelled && $0.workout.type != .race }
        var out: [WorkoutEvent] = []
        for var event in paced.sorted(by: { $0.date < $1.date }) {
            if event.workout.type != .race, !event.workout.isRunWalkPlan {
                let monthAgo = cal.date(byAdding: .day, value: -30, to: event.date) ?? event.date
                let longest = done.filter { $0.date >= monthAgo && $0.date < event.date }.map(\.workout.duration).max() ?? 0
                let cap = runGrowthCap(afterLongest: longest)
                // From a real run of half an hour (shorter ones can't grow in five-minute steps)...
                var limit = longest >= 1800 ? cap : .max
                // ...and never past the unpaced length by more than the month allows.
                if let before = planned[event.id], event.workout.duration > before { limit = min(limit, max(before, cap)) }
                if event.workout.duration > limit { event.workout = rescaledV3(event.workout, toSeconds: limit) }
            }
            out.append(event)
            if event.workout.type != .race { done.append(event) }
        }
        return out
    }
}
