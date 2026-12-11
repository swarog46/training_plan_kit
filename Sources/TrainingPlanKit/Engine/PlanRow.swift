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
        guard config.carried == nil, let plans = plans[name(config)], let longest = plans.keys.max(), let shortest = plans.keys.min(),
              weeks >= shortest, weeks <= longest + 12 else { return nil }
        if let rows = plans[weeks] { return rows }
        if let next = plans.keys.filter({ $0 > weeks }).min(), var rows = plans[next] {
            // Between two lengths: the longer plan without its second week.
            while rows.count > weeks - 1 { rows.remove(at: 1) }
            return rows
        }
        // Longer than any: the opening block repeats.
        guard var rows = plans[longest] else { return nil }
        let block = Array(rows.prefix((rows.firstIndex(where: \.recovery) ?? 3) + 1))
        while rows.count < weeks - 1 { rows.insert(contentsOf: block.suffix(weeks - 1 - rows.count), at: 0) }
        return rows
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
