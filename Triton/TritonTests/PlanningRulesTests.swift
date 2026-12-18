import XCTest
@testable import Triton

@MainActor
final class PlanningRulesTests: XCTestCase {
    private func period(_ offset: Int, from start: Date) -> Date {
        BudgetPeriod.utc.date(byAdding: .month, value: offset, to: start)!
    }

    func testRulesAreStoredAndReadBack() {
        let budget = Budget.inMemory()
        let start = budget.planningStart
        XCTAssertEqual(budget.planningRules, PlanningRules())

        let schedule = BillSchedule(amount: 60_000, nextDue: period(5, from: start), repeatMonths: 6,
                                    strategy: .window(months: 3), reserved: 10_000, anchor: start)
        let goal = GoalPlan(rule: .percent(10), deadline: period(8, from: start))
        XCTAssertTrue(budget.setBillSchedule(schedule, for: .carInsurance))
        XCTAssertTrue(budget.setGoalPlan(goal, for: .japan))
        XCTAssertTrue(budget.setGoalPlan(GoalPlan(rule: .remainder, deadline: nil), for: .emergency))
        XCTAssertTrue(budget.setGoalOrder([.japan, .emergency]))
        XCTAssertTrue(budget.setFreeMoneyFloor(50_000))

        let rules = budget.planningRules
        XCTAssertEqual(rules.floor, 50_000)
        XCTAssertEqual(rules.bills, [.carInsurance: schedule])
        XCTAssertEqual(rules.goals[.japan], goal)
        XCTAssertEqual(rules.goals[.emergency]?.rule, .remainder)
        XCTAssertEqual(rules.goalOrder, [.japan, .emergency])
        XCTAssertEqual(budget.cashFlowPlan.goals.map(\.pocket), [.japan, .emergency])

        XCTAssertTrue(budget.setBillSchedule(nil, for: .carInsurance))
        XCTAssertTrue(budget.planningRules.bills.isEmpty)
    }

    func testRulesThatMakeNoSenseAreRefused() {
        let budget = Budget.inMemory()
        let start = budget.planningStart
        let schedule = BillSchedule(amount: 60_000, nextDue: start, repeatMonths: nil, strategy: .even, anchor: start)

        XCTAssertFalse(budget.setBillSchedule(schedule, for: .japan))
        XCTAssertFalse(budget.setBillSchedule(BillSchedule(amount: 0, nextDue: start, repeatMonths: nil,
                                                           strategy: .even, anchor: start), for: .carInsurance))
        XCTAssertFalse(budget.setGoalPlan(GoalPlan(rule: .percent(0), deadline: nil), for: .japan))
        XCTAssertFalse(budget.setGoalPlan(GoalPlan(rule: .fixed(100), deadline: nil), for: .groceries))
        XCTAssertFalse(budget.setFreeMoneyFloor(-1))
        XCTAssertEqual(budget.planningRules, PlanningRules())
    }

    func testThePlanLooksAYearAheadAndEveryMonthAddsUp() {
        let budget = Budget.inMemory()
        let plan = budget.cashFlowPlan

        XCTAssertEqual(plan.months.count, Budget.planningHorizon)
        XCTAssertEqual(plan.months.first?.period, budget.planningStart)
        XCTAssertEqual(plan.months[1].income, 360_000)
        XCTAssertTrue(plan.months[5].isEstimate)
        for month in plan.months where month.billShortfall == 0 {
            XCTAssertEqual(month.income - month.bills - month.setAsideTotal, month.freeMoney + month.goalTotal)
        }
    }

    func testAScheduledBillLeavesTheMonthlyBillsAndIsSetAsideInstead() throws {
        let budget = Budget.inMemory()
        let start = budget.planningStart
        let usual = budget.currentMonth.planned(.groceries)
        XCTAssertGreaterThan(usual, 0)
        let before = budget.cashFlowPlan.months[1]

        XCTAssertTrue(budget.setBillSchedule(
            BillSchedule(amount: 90_000, nextDue: period(2, from: start), repeatMonths: nil,
                         strategy: .even, anchor: start), for: .groceries))
        let after = budget.cashFlowPlan.months[1]

        XCTAssertEqual(after.bills, before.bills - usual)
        XCTAssertEqual(after.setAsides.map(\.pocket), [.groceries])
        XCTAssertEqual(after.setAsides.first?.amount, 30_000)
        XCTAssertEqual(after.setAsides.first?.reservedBefore, 30_000)
        XCTAssertTrue(budget.cashFlowPlan.months[3].setAsides.isEmpty)
    }

    func testAGoalWithoutARuleKeepsItsPlannedAmount() throws {
        let budget = Budget.inMemory()
        let planned = budget.currentMonth.planned(.japan)
        XCTAssertGreaterThan(planned, 0)

        let outlook = try XCTUnwrap(budget.cashFlowPlan.outlook(for: .japan))
        XCTAssertEqual(outlook.rule, .fixed(planned))
        XCTAssertNil(outlook.deadline)
    }

    func testAScheduleReplaysFromTheMonthItWasEntered() throws {
        let start = BudgetPeriod.key(for: Date(timeIntervalSinceReferenceDate: 0))
        var schedule = BillSchedule(amount: 60_000, nextDue: period(5, from: start), repeatMonths: nil,
                                    strategy: .even, anchor: start)

        let later = try XCTUnwrap(schedule.funding(from: period(2, from: start)))
        XCTAssertEqual(later.firstDue, 3)
        XCTAssertEqual(later.reserved, 20_000)
        XCTAssertEqual(later.setAside(in: 0), 10_000)
        XCTAssertNil(schedule.funding(from: period(6, from: start)))

        schedule.repeatMonths = 6
        let nextCycle = try XCTUnwrap(schedule.funding(from: period(6, from: start)))
        XCTAssertEqual(nextCycle.firstDue, 5)
        XCTAssertEqual(nextCycle.reserved, 0)
        XCTAssertEqual(nextCycle.setAside(in: 0), 10_000)
    }

    func testEditingStartsFromWhatIsTrueNow() throws {
        let budget = Budget.inMemory()
        let start = budget.planningStart
        let earlier = period(-2, from: start)
        XCTAssertTrue(budget.setBillSchedule(
            BillSchedule(amount: 60_000, nextDue: period(3, from: start), repeatMonths: 6,
                         strategy: .even, anchor: earlier), for: .carInsurance))

        let current = try XCTUnwrap(budget.currentSchedule(for: .carInsurance))
        XCTAssertEqual(current.anchor, start)
        XCTAssertEqual(current.nextDue, period(3, from: start))
        XCTAssertEqual(current.reserved, 20_000)
    }
}
