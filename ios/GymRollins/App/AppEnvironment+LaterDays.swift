import Foundation
import GymCore
import GymData

/// Later days on Today (owner, 2026-11-10): a later day is edited like today, for that date only. The owner's change
/// waits in `LaterDayPlanStore` until the day, when it becomes today's stored plan. An agent's planned switch for a
/// date (`PlannedSwitchStore`) and the owner's change replace each other: the newer one wins.
extension AppEnvironment {
    /// The later day Today shows.
    struct LaterDay {
        let plan: TodayPlan
        /// The workout the week has on that day (nil: a rest day, or its workout is paused).
        let scheduled: Routine?
        /// The owner or an agent changed this date: Today says so and offers Reset this day.
        let changed: Bool
    }

    /// The later day `date` falls on: the owner's change for it, else an agent's planned switch, else the week (a
    /// rest day is an empty plan). A change that no longer applies is removed; nothing is taken.
    func laterDay(on date: Date) throws -> LaterDay {
        let all = try routines.all()
        let (plan, scheduled) = laterDayPlan(on: date, routines: all, schedule: try routines.schedule())
        let store = LaterDayPlanStore(defaults: defaults)
        if store.days().contains(plan.day),
           store.plan(day: plan.day, routines: all, scheduled: scheduled?.id) == nil {
            store.remove(day: plan.day)
        }
        return LaterDay(plan: plan, scheduled: scheduled, changed: isLaterDayChanged(plan))
    }

    /// The same plan, and the workout the week has on that day, without removing or taking anything: a change that
    /// doesn't apply right now is passed over and stays stored.
    func laterDayPlan(on date: Date, routines all: [Routine],
                      schedule: WeekSchedule) -> (plan: TodayPlan, scheduled: Routine?) {
        let routine = schedule.routineId(on: date).flatMap { id in all.first { $0.id == id } }
        let scheduled = routine?.paused == true ? nil : routine
        let day = TodayPlan.dayKey(date)
        let plan = LaterDayPlanStore(defaults: defaults).plan(day: day, routines: all, scheduled: scheduled?.id)
            ?? DayPreview.plan(day: day, scheduled: scheduled, routines: all,
                               planned: PlannedSwitchStore(defaults: defaults).all()[day])
            ?? TodayPlan(day: day, kind: .empty, base: nil, exercises: [], edited: false)
        return (plan, scheduled)
    }

    /// Where Today's editor keeps changes to the later day `date` falls on.
    func laterDaySaver(on date: Date, scheduled: UUID?) -> LaterDayPlanSaver {
        LaterDayPlanSaver(day: TodayPlan.dayKey(date), scheduled: scheduled, defaults: defaults) { [weak self] in
            self?.laterDaysChanged()
        }
    }

    /// Whether the later day shown as `plan` differs from the week: the owner's change is stored for it, or it shows
    /// an agent's planned switch.
    func isLaterDayChanged(_ plan: TodayPlan) -> Bool {
        LaterDayPlanStore(defaults: defaults).days().contains(plan.day)
            || (plan.kind == .switched && PlannedSwitchStore(defaults: defaults).all()[plan.day] == plan.base?.id)
    }

    /// Reset this day: the date follows the week again (the owner's change and an agent's switch for it go).
    func resetLaterDay(_ day: String) {
        LaterDayPlanStore(defaults: defaults).remove(day: day)
        PlannedSwitchStore(defaults: defaults).remove(day: day)
        laterDaysChanged()
    }

    /// On the day itself: the owner's change for it, taken from `LaterDayPlanStore` and stored as today's plan (unless
    /// today already has one). Nil when there is none or it no longer applies.
    func takeLaterDayPlan(day: String, routines all: [Routine], scheduled: Routine?) -> TodayPlan? {
        guard let plan = LaterDayPlanStore(defaults: defaults).take(day: day),
              plan.base.map({ base in all.contains { $0.id == base.id } }) ?? true,
              let current = TodayPlanStore.current(plan, routines: all, scheduled: scheduled?.id) else { return nil }
        let store = TodayPlanStore(defaults: defaults) // no revision bump: this runs while the plan is being read
        guard store.load(day: day, routineIds: Set(all.map(\.id))) == nil else { return nil }
        store.save(current)
        return current
    }
}

/// Where Today's editor keeps a later day's changes: `LaterDayPlanStore`. Saving also drops an agent's planned switch
/// for that date (the owner's change is the newer one); a plan that is the day as planned is no change.
struct LaterDayPlanSaver: TodayPlanSaving {
    let day: String
    /// The workout the week has on that day (nil: a rest day).
    let scheduled: UUID?
    let defaults: UserDefaults
    /// Called after every save or clear, like `TodayPlanStore.onChange`.
    let onChange: () -> Void

    func save(_ plan: TodayPlan) {
        PlannedSwitchStore(defaults: defaults).remove(day: day)
        let store = LaterDayPlanStore(defaults: defaults)
        let asPlanned = !plan.hasTodayChanges || (scheduled == nil && plan.kind == .empty && plan.exercises.isEmpty)
        if asPlanned { store.remove(day: day) } else { store.save(plan) }
        onChange()
    }

    func clear() {
        PlannedSwitchStore(defaults: defaults).remove(day: day)
        LaterDayPlanStore(defaults: defaults).remove(day: day)
        onChange()
    }
}
