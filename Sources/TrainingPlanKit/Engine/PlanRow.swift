//
//  PlanRow.swift
//  TrainingPlanKit
//
//  Race plans written out week by week, one set per runner level and distance (PlanTables.swift).
//  A row is one week: its minutes, its long run and its hard sessions.
//

import Foundation

struct PlanRow {
    /// A fartlek jogs as long as it runs fast. A pyramid is one set, a minute up to `minutes` and
    /// back down. A combo is threshold reps with four fast minutes to end on.
    enum Kind: Character { case hills = "H", threshold = "T", intervals = "V", racePace = "R", fartlek = "F", pyramid = "Y", combo = "C", trial = "E" }
    struct Reps { var kind: Kind; var reps: Int; var minutes: Double }

    var minutes: Int
    var long: Int
    /// Race-pace blocks inside the long run.
    var longFast: Reps?
    var hard: [Reps]
    var recovery: Bool

    /// The weeks before race week for a plan of this many weeks. A season's later blocks start
    /// from carried fitness and stay with the curve.
    static func plan(_ config: PlanConfiguration, weeks: Int) -> [PlanRow]? {
        guard var rows = written(config, weeks: weeks) else { return nil }
        if let now = config.currentRunning, let first = rows.first {
            // The rows are for the plan's usual days.
            let scale = Double(minutes(first, config)) / Double(max(1, first.minutes))
            rows = started(rows, week: Double(now.week) / max(0.3, scale), long: Double(now.longRun))
        }
        guard config.maxQualitySessions == .max else { return tested(rows, config) }
        // Harder: an extra rep in the hard sessions and a little more running, up to the taper.
        let peak = rows.lastIndex { row in row.minutes == rows.map(\.minutes).max() } ?? 0
        return tested(rows.enumerated().map { $0 <= peak && !$1.recovery ? $1.harder : $1 }, config)
    }

    /// A 5K or 10K plan of eight weeks or more with a time trial about halfway, in place of a hard
    /// session: after a recovery week where it can be, and at least three weeks before the race, so
    /// there are weeks left to run at the paces it finds. Pro plans keep their goal's paces.
    private static func tested(_ rows: [PlanRow], _ config: PlanConfiguration) -> [PlanRow] {
        guard (5000...10000).contains(config.distance), config.runnerLevel != .competitive, rows.count >= 7 else { return rows }
        let aim = Double(rows.count) - max(3, min(6, Double(rows.count) * 0.45))
        func distance(_ i: Int) -> Double { abs(Double(i) - aim) - (rows[i - 1].recovery ? 1.5 : 0) }
        let weeks = rows.indices.filter { $0 >= 2 && $0 <= rows.count - 3 && !rows[$0].recovery && rows[$0].longFast == nil && !rows[$0].hard.isEmpty }
        guard let week = weeks.min(by: { distance($0) < distance($1) }) else { return rows }
        var out = rows
        // The threshold session stays where there is another to give up.
        let index = rows[week].hard.firstIndex { $0.kind != .threshold && $0.kind != .combo } ?? 0
        out[week].hard[index] = Reps(kind: .trial, reps: 1, minutes: config.runnerLevel == .beginner ? 15 : 20)
        return out
    }

    private static func written(_ config: PlanConfiguration, weeks: Int) -> [PlanRow]? {
        guard config.carried == nil, let plans = plans[name(config)], let longest = plans.keys.max(), let shortest = plans.keys.min(),
              weeks >= 2 else { return nil }
        if let rows = plans[weeks] { return rows }
        if weeks < shortest, let rows = plans[shortest] { return shortened(rows, to: weeks - 1) }
        if let next = plans.keys.filter({ $0 > weeks }).min(), var rows = plans[next] {
            // Between two lengths: the longer plan without its second week, or a later one when
            // that would bring its first recovery week too early.
            // A beginner's plan keeps its two easy opening weeks.
            let gentle = rows.prefix(2).allSatisfy(\.hard.isEmpty)
            while rows.count > weeks - 1 {
                rows.remove(at: gentle ? max(2, spare(rows)) : (rows.firstIndex(where: \.recovery) ?? 9) > 3 ? 1 : spare(rows))
            }
            return rows
        }
        // Longer than any: easy base weeks first, building up to the longest plan's own start.
        guard let rows = plans[longest] else { return nil }
        return base(weeks - 1 - rows.count, before: rows) + rows
    }

    /// Weeks of base building before a plan: from a little under its first week up to it, one
    /// hard session a week that changes from week to week, and every fourth week easy.
    private static func base(_ count: Int, before rows: [PlanRow]) -> [PlanRow] {
        guard let first = rows.first, count > 0 else { return [] }
        // The plan's own first session of each kind is what the base builds up to.
        let sessions = [Kind.hills, .threshold, .intervals].compactMap { kind in
            rows.lazy.filter { !$0.recovery }.flatMap(\.hard).first { $0.kind == kind }
        } + [Reps(kind: .fartlek, reps: 8, minutes: 1)]
        let opening = count >= 4 ? 0.88 : 0.95
        // A plan that starts with easy weeks (a beginner's) gets easy first weeks here too.
        let gentle = rows.prefix(2).allSatisfy(\.hard.isEmpty)
        var hardWeeks = 0
        return (0..<count).map { week in
            let done = Double(week) / Double(count)
            let share = opening + (1 - opening) * done
            // Counting back from the plan's start, whose own first recovery week comes later.
            let recovery = week >= 2 && (count - week) % 4 == 1
            var row = PlanRow(minutes: PlanCurve.round5(Double(first.minutes) * share * (recovery ? 0.82 : 1)),
                              long: PlanCurve.round5(Double(first.long) * share * (recovery ? 0.85 : 1)), longFast: nil, hard: [], recovery: recovery)
            // The first week or two are all easy, then hills, threshold and so on in turn.
            if !recovery, !sessions.isEmpty, gentle ? week > 1 : week > 0 || count < 3 {
                let session = sessions[hardWeeks % sessions.count]
                hardWeeks += 1
                let reps = session.reps <= 2 ? session.reps : max(2, Int((Double(session.reps) * (0.6 + 0.4 * done)).rounded()))
                row.hard = [Reps(kind: session.kind, reps: reps, minutes: session.minutes)]
            }
            return row
        }
    }

    /// The plan started from what the runner runs now. Someone running less builds up to it by a
    /// tenth a week, and never past it; someone running more keeps part of what they have.
    private static func started(_ rows: [PlanRow], week now: Double, long: Double) -> [PlanRow] {
        guard let first = rows.first, now > 0 else { return rows }
        let peak = rows.indices.max { rows[$0].minutes < rows[$1].minutes } ?? 0
        let ratio = now / Double(first.minutes)
        guard ratio < 0.9 || ratio > 1.1 else { return rows }
        func less(_ r: Reps, _ share: Double) -> Reps {
            if r.kind == .pyramid { return Reps(kind: r.kind, reps: 1, minutes: max(2, (r.minutes * share).rounded())) }
            return Reps(kind: r.kind, reps: max(min(2, r.reps), Int((Double(r.reps) * share).rounded())), minutes: r.reps == 1 ? max(8, (r.minutes * share).rounded()) : r.minutes)
        }
        if ratio < 1 {
            var level = max(now * 1.1, Double(first.minutes) * 0.4)
            var longest = max(min(long * 1.1, Double(first.long)), Double(first.long) * 0.4)
            let fullest = Double(rows[peak].minutes)
            var reached = 0.0
            return rows.enumerated().map { week, row in
                var row = row
                let planned = Double(row.minutes)
                // The taper is a taper from what was reached.
                if week > peak { level = min(level, reached * planned / fullest) }
                row.minutes = min(row.minutes, Int(level * (row.recovery ? 0.82 : 1)))
                row.long = min(row.long, Int(longest * (row.recovery ? 0.85 : 1)))
                let share = Double(row.minutes) / planned
                if share < 0.95 {
                    row.hard = row.hard.map { less($0, share) }
                    if share < 0.7 { row.hard = Array(row.hard.prefix(1)) }
                    row.longFast = share < 0.7 ? nil : row.longFast.map { less($0, share) }
                }
                reached = max(reached, Double(row.minutes))
                if !row.recovery, week < peak { level = min(level * 1.1, max(planned, level)); longest *= 1.12 }
                return row
            }
        }
        // A third of the difference is left at the peak and after it.
        let more = min(ratio, 1.4) - 1
        let longest = rows.map(\.long).max() ?? first.long
        return rows.enumerated().map { week, row in
            var row = row
            let left = peak == 0 ? 1.0 / 3 : 1 - 2.0 / 3 * min(1, Double(week) / Double(peak))
            row.minutes = Int(Double(row.minutes) * (1 + more * left))
            if week < peak, !row.recovery { row.long = max(row.long, Int(min(long, Double(longest) * 0.85, Double(row.minutes) * 0.4))) }
            return row
        }
    }

    /// The longest stretch without a recovery week, the later of two equal ones. The last two
    /// weeks do not count.
    private static func stretch(_ rows: [PlanRow]) -> (start: Int, length: Int) {
        var best = (start: 0, length: 0), start = 0
        for (week, row) in rows.enumerated().dropLast(2) {
            if row.recovery { start = week + 1 } else if week + 1 - start >= best.length { best = (start, week + 1 - start) }
        }
        return best
    }

    /// The week to leave out: the second of that stretch.
    private static func spare(_ rows: [PlanRow]) -> Int {
        let stretch = stretch(rows)
        return min(stretch.start + (stretch.length > 1 ? 1 : 0), rows.count - 1)
    }

    /// A plan too short to build in: the same first week and the same end, held to what
    /// can be built up to from that first week.
    private static func shortened(_ plan: [PlanRow], to count: Int) -> [PlanRow] {
        guard let first = plan.first else { return [] }
        var rows = plan
        // Weeks go from the longest stretches, and a recovery week when they are all short.
        while rows.count > max(count, 2) {
            if stretch(rows).length <= 2, let i = rows.lastIndex(where: \.recovery) { rows.remove(at: i) }
            else { rows.remove(at: spare(rows)) }
        }
        if count == 1 { rows = Array(rows.suffix(1)) }
        // The table's own taper: its last week against its biggest.
        let taper = (Double(plan.last!.minutes) / Double(max(1, plan.dropLast().map(\.minutes).max() ?? 1)),
                     Double(plan.last!.long) / Double(max(1, plan.dropLast().map(\.long).max() ?? 1)))
        var out = rows.enumerated().map { week, row in
            var row = row
            let share = min(1, Double(first.minutes) * (1 + 0.08 * Double(week)) / Double(row.minutes))
            row.minutes = Int(Double(row.minutes) * share)
            row.long = min(row.long, Int(Double(first.long) * (1 + 0.12 * Double(week))))
            func less(_ r: Reps) -> Reps { Reps(kind: r.kind, reps: max(min(2, r.reps), Int((Double(r.reps) * share).rounded())), minutes: r.minutes) }
            row.hard = row.hard.map(less)
            row.longFast = row.longFast.map(less)
            return row
        }
        // Capped from the first week, the last could end the biggest: it keeps the taper.
        if out.count >= 3, taper.0 < 1, let peak = out.dropLast().map(\.minutes).max(), let longest = out.dropLast().map(\.long).max() {
            out[out.count - 1].minutes = min(out[out.count - 1].minutes, PlanCurve.round5(Double(peak) * taper.0))
            out[out.count - 1].long = min(out[out.count - 1].long, PlanCurve.round5(Double(longest) * min(1, taper.1)))
        }
        return out
    }

    private var harder: PlanRow {
        var row = self
        func more(_ r: Reps) -> Reps {
            r.reps == 1 ? Reps(kind: r.kind, reps: 1, minutes: r.minutes + (r.kind == .pyramid ? 1 : 3)) : Reps(kind: r.kind, reps: r.reps + 1, minutes: r.minutes)
        }
        row.hard = hard.map(more)
        let added = zip(row.hard, hard).reduce(0.0) { $0 + Double($1.0.reps) * $1.0.minutes - Double($1.1.reps) * $1.1.minutes }
        row.minutes = Int(Double(minutes) * 1.03 + added * 1.4)
        return row
    }

    /// The weeks of a plan without a race: VO2 max, maintenance, Short Runs.
    static func cycle(_ config: PlanConfiguration) -> [PlanRow]? {
        if config.isVO2Max { return cycles["\(config.runnerLevel.rawValue) vo2"] }
        guard config.distance == 0, config.fixedProtocol == nil else { return nil }
        return cycles["\(config.runnerLevel.rawValue) \(config.isShortRuns ? "short" : "maintenance")"]
    }

    private static let cycles = cycleTables.mapValues { $0.split(separator: ";").compactMap { row(String($0)) } }

    static func minutes(_ row: PlanRow, _ config: PlanConfiguration) -> Int {
        // Beginner maintenance and Short Runs are written for three days.
        let usual = config.distance == 0 && !config.isVO2Max ? Double(max(3, PlanCurve.usualDays(config))) : Double(PlanCurve.usualDays(config))
        return PlanCurve.round5(Double(row.minutes) * (0.4 + 0.6 * Double(config.trainingDays.count) / usual))
    }

    private static func name(_ config: PlanConfiguration) -> String {
        let distance: String
        switch config.distance {
        case ..<7500: distance = "5K"
        case ..<12500: distance = "10K"
        case ..<18000: distance = "15K"
        case ..<25000: distance = "21K"
        case ..<35000: distance = "30K"
        case ..<44000: distance = "42K"
        default: distance = "50K"
        }
        return "\(config.runnerLevel.rawValue) \(distance)"
    }

    private static let plans: [String: [Int: [PlanRow]]] = planTables.mapValues { text in
        var out: [Int: [PlanRow]] = [:]
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2, let weeks = Int(parts[0]) else { continue }
            out[weeks] = parts[1].split(separator: ";").compactMap { row(String($0)) }
        }
        return out.filter { $0.value.count == $0.key - 1 }
    }

    /// "195 L60+R3x5 T3x8 V5x3 *": minutes, long run and its fast part, hard sessions, * recovery.
    private static func row(_ text: String) -> PlanRow? {
        var words = text.split(separator: " ").map(String.init)
        let recovery = words.last == "*"
        if recovery { words.removeLast() }
        guard words.count >= 2, let minutes = Int(words[0]), words[1].first == "L" else { return nil }
        let long = words[1].dropFirst().split(separator: "+").map(String.init)
        guard let first = long.first.flatMap({ Int($0) }) else { return nil }
        return PlanRow(minutes: minutes, long: first, longFast: long.count > 1 ? reps(long[1]) : nil,
                       hard: words.dropFirst(2).compactMap { reps($0) }, recovery: recovery)
    }

    private static func reps(_ text: String) -> Reps? {
        guard let kind = text.first.flatMap({ Kind(rawValue: $0) }) else { return nil }
        let parts = text.dropFirst().split(separator: "x")
        guard parts.count == 2, let n = Int(parts[0]), n > 0, let minutes = Double(String(parts[1])) else { return nil }
        return Reps(kind: kind, reps: n, minutes: max(0.5, (minutes * 2).rounded() / 2))
    }
}
