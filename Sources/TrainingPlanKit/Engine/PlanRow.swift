//
//  PlanRow.swift
//  TrainingPlanKit
//
//  Race plans written out week by week, one set per runner level and distance (PlanTables.swift).
//  A row is one week: its minutes, its long run and its hard sessions.
//

import Foundation

struct PlanRow {
    enum Kind: Character { case hills = "H", threshold = "T", intervals = "V", racePace = "R" }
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
        guard let rows = written(config, weeks: weeks) else { return nil }
        guard config.maxQualitySessions == .max else { return rows }
        // Harder: an extra rep in the hard sessions and a little more running, up to the taper.
        let peak = rows.lastIndex { row in row.minutes == rows.map(\.minutes).max() } ?? 0
        return rows.enumerated().map { $0 <= peak && !$1.recovery ? $1.harder : $1 }
    }

    private static func written(_ config: PlanConfiguration, weeks: Int) -> [PlanRow]? {
        guard config.carried == nil, let plans = plans[name(config)], let longest = plans.keys.max(), let shortest = plans.keys.min(),
              weeks >= 2 else { return nil }
        if let rows = plans[weeks] { return rows }
        if weeks < shortest, let rows = plans[shortest] { return shortened(rows, to: weeks - 1) }
        if let next = plans.keys.filter({ $0 > weeks }).min(), var rows = plans[next] {
            // Between two lengths: the longer plan without its second week, or a later one when
            // that would bring its first recovery week too early.
            while rows.count > weeks - 1 { rows.remove(at: (rows.firstIndex(where: \.recovery) ?? 9) > 3 ? 1 : spare(rows)) }
            return rows
        }
        // Longer than any: the opening block repeats, after its first week or two when a whole
        // one does not fit. A plan never opens with a recovery week.
        guard var rows = plans[longest] else { return nil }
        let block = Array(rows.prefix((rows.firstIndex(where: \.recovery) ?? 3) + 1))
        while rows.count + block.count <= weeks - 1 { rows.insert(contentsOf: block, at: 0) }
        let left = weeks - 1 - rows.count
        if left >= 3 { rows.insert(contentsOf: block.prefix(left - 1) + block.suffix(1), at: 0) } else { rows.insert(contentsOf: block.prefix(left), at: 0) }
        return rows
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
        return rows.enumerated().map { week, row in
            var row = row
            let share = min(1, Double(first.minutes) * (1 + 0.08 * Double(week)) / Double(row.minutes))
            row.minutes = Int(Double(row.minutes) * share)
            row.long = min(row.long, Int(Double(first.long) * (1 + 0.12 * Double(week))))
            func less(_ r: Reps) -> Reps { Reps(kind: r.kind, reps: max(min(2, r.reps), Int((Double(r.reps) * share).rounded())), minutes: r.minutes) }
            row.hard = row.hard.map(less)
            row.longFast = row.longFast.map(less)
            return row
        }
    }

    private var harder: PlanRow {
        var row = self
        func more(_ r: Reps) -> Reps {
            r.reps == 1 ? Reps(kind: r.kind, reps: 1, minutes: r.minutes + 3) : Reps(kind: r.kind, reps: r.reps + 1, minutes: r.minutes)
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
