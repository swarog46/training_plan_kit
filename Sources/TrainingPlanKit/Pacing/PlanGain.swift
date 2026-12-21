//
//  PlanGain.swift
//  TrainingPlanKit
//
//  How much fitter a 1.16 plan is expected to make a runner, from the running it really holds:
//  the numbers behind the predicted finish and the paces a plan works toward. Classic plans
//  keep the app's own, larger numbers.
//

import Foundation

public enum PlanGain {
    /// Average miles and hard sessions a week, race week aside, as measured on the plans.
    static func training(_ level: RunnerLevel, distanceMeters: Int) -> (miles: Double, hard: Double) {
        let rows: [(miles: Double, hard: Double)]   // 5K, 10K, 15K and 10 mile, half, 30K, marathon, 50K
        switch level {
        case .beginner:     rows = [(6, 0.7), (7, 0.8), (12, 0.7), (13, 0.8), (16, 0.7), (19, 0.7), (19, 0.7)]
        case .intermediate: rows = [(12, 1.4), (18, 1.2), (24, 1.4), (25, 1.4), (26, 1.5), (28, 1.4), (31, 1.3)]
        case .advanced:     rows = [(26, 1.7), (29, 1.8), (33, 1.7), (35, 1.8), (37, 1.5), (44, 1.6), (41, 1.4)]
        case .competitive:  rows = [(40, 1.8), (42, 1.8), (45, 1.8), (45, 1.8), (48, 1.7), (52, 1.7), (52, 1.7)]
        }
        switch distanceMeters {
        case ..<7500: return rows[0]
        case ..<12500: return rows[1]
        case ..<18000: return rows[2]
        case ..<25000: return rows[3]
        case ..<35000: return rows[4]
        case ..<44000: return rows[5]
        default: return rows[6]
        }
    }

    /// VDOT gained a week: 0.005 a weekly mile and 0.04 a hard session, a little more for new runners.
    public static func perWeek(_ level: RunnerLevel, distanceMeters: Int, current: VDOT) -> Double {
        let week = training(level, distanceMeters: distanceMeters)
        // A Pro is near their ceiling and gains half as fast.
        return (0.005 * week.miles + 0.04 * week.hard) * (level == .competitive ? 0.5 : 1) * VDOT.newnessBoost(current: current)
    }

    /// The most a whole plan can add.
    public static func ceiling(_ level: RunnerLevel, current: VDOT) -> Double {
        let base: Double
        switch level {
        case .beginner: base = 8
        case .intermediate: base = 9
        case .advanced: base = 10
        case .competitive: base = 8
        }
        return VDOT.adaptationCeiling(baseCap: base, current: current)
    }

    /// The fitness a runner is expected to reach on a plan of `weeks`. `kept`: the share of its
    /// running left within a runner's time limits (`trainingKept`).
    public static func fitness(after weeks: Int, level: RunnerLevel, distanceMeters: Int, current: VDOT, kept: Double = 1) -> VDOT {
        current.projected(afterWeeks: weeks, perWeek: perWeek(level, distanceMeters: distanceMeters, current: current) * kept,
                          adaptationCeiling: ceiling(level, current: current))
    }
}
