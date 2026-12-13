
## fix89 (middle setting + sanity sweep)
- 5K race-pace reps reach goal by ~60% of plan, never >2.5% faster than the day's race pace.
- Beginner 10K peak long runs back to 64-68 min; 6w beginner 5K easy in week 2; base weeks before a gentle (beginner) table are easy for 2 weeks; beginner 15K/10mi 16w peak long 82.
- Sweep: 702 plans (4 levels x 8 distances x 6-24w x VDOT 30/42/55) through RunPlan-Study/engine116/chk_all.py (pacejson). At or above min weeks: no early beginner hard work, no >1 hard day for beginners, no back-to-back hard days, no pace outside 5K-pace..easy bounds, no long-run jumps >15%.

## App wiring (runplan worktree /Users/dansh/Sandbox/runplan-116, branch feature/1.16-plans, local only)
- 3d4bb2d: PlanOptions.curve/currentWeek/currentLongRun; single plans (incl. C25K, protocols, maintenance) use .curve, seasons stay classic; recent running = last 28 days of HealthKitManager.runningWorkouts; predicted finish + pace anchors use PlanGain for curve plans. Also split a slow type-check in YearRecapStoryView.
- 44ee742: C25K copy (by feel, walk breaks in the graduation 5K fine, final stage 20-30 min), 9 languages + en-XA.
- App tests 905/905 pass (2 skipped).
- Open: "repeat this week" UI (kit has config.repeatedWeeks, not yet in PlanOptions); recalibration paths still use the app's old gain model; demo plan + onboarding maintenance stay classic.
