import XCTest
@testable import Triton

final class CashFlowPlanTests: XCTestCase {
    private func period(_ offset: Int) -> Date {
        BudgetPeriod.utc.date(byAdding: .month, value: offset,
                              to: BudgetPeriod.key(for: Date(timeIntervalSinceReferenceDate: 0)))!
    }

    private func months(_ incomes: [Int], bills: Int = 0) -> [CashFlowPlan.MonthInput] {
        incomes.enumerated().map { CashFlowPlan.MonthInput(period: period($0.offset), income: $0.element, bills: bills) }
    }

    private func schedule(_ funding: BillFunding, through last: Int) -> [Int] {
        (0...last).map { funding.setAside(in: $0) }
    }

    func testEachFundingStrategySpreadsTheSameBillDifferently() {
        func funding(_ strategy: FundingStrategy) -> BillFunding {
            BillFunding(amount: 60_000, firstDue: 5, repeatMonths: nil, strategy: strategy)
        }

        XCTAssertEqual(schedule(funding(.even), through: 5), [10_000, 10_000, 10_000, 10_000, 10_000, 10_000])
        XCTAssertEqual(schedule(funding(.window(months: 3)), through: 5), [0, 0, 0, 20_000, 20_000, 20_000])
        XCTAssertEqual(schedule(funding(.lastMinute(percentBefore: 50)), through: 5), [0, 0, 0, 0, 30_000, 30_000])
        XCTAssertEqual(schedule(funding(.payWhenDue), through: 5), [0, 0, 0, 0, 0, 60_000])
        XCTAssertEqual(funding(.even).setAside(in: 6), 0)
        XCTAssertEqual(funding(.window(months: 3)).reserved(before: 5), 40_000)
    }

    func testMoneyAlreadySetAsideLowersWhatIsLeftToSave() {
        let funding = BillFunding(amount: 60_000, firstDue: 3, repeatMonths: nil, strategy: .even, reserved: 20_000)

        XCTAssertEqual(schedule(funding, through: 3), [10_000, 10_000, 10_000, 10_000])
        XCTAssertEqual(funding.reserved(before: 0), 20_000)
        XCTAssertEqual(funding.reserved(before: 2), 40_000)
    }

    func testUnevenCentsLandInTheDueMonth() {
        let funding = BillFunding(amount: 10_000, firstDue: 2, repeatMonths: nil, strategy: .even)

        XCTAssertEqual(schedule(funding, through: 2), [3_333, 3_333, 3_334])
    }

    func testARepeatingBillStartsItsNextCycleAfterItIsPaid() {
        let funding = BillFunding(amount: 60_000, firstDue: 1, repeatMonths: 6, strategy: .window(months: 3))

        XCTAssertEqual(schedule(funding, through: 7), [30_000, 30_000, 0, 0, 0, 20_000, 20_000, 20_000])
        XCTAssertTrue(funding.isDue(in: 1))
        XCTAssertTrue(funding.isDue(in: 7))
        XCTAssertFalse(funding.isDue(in: 6))
        XCTAssertEqual(funding.reserved(before: 7), 40_000)
    }

    /// The household from the design: $4,600 income, $2,900 monthly bills, a $500 floor and four goals.
    /// Two everyday envelopes stand in for the third and fourth goal, which the engine doesn't mind.
    func testTheSamePassHandlesANormalARampUpAndATightMonth() {
        var input = CashFlowPlan.Input(months: months([460_000, 460_000, 460_000, 460_000, 390_000], bills: 290_000))
        input.floor = 50_000
        input.bills = [
            .init(pocket: .carInsurance,
                  funding: BillFunding(amount: 60_000, firstDue: 3, repeatMonths: 6, strategy: .window(months: 3))),
            .init(pocket: .transportation,
                  funding: BillFunding(amount: 15_000, firstDue: 4, repeatMonths: nil, strategy: .payWhenDue))
        ]
        input.goals = [
            .init(pocket: .emergency, rule: .fixed(30_000), saved: 0),
            .init(pocket: .japan, rule: .fixed(20_000), saved: 0),
            .init(pocket: .videoGames, rule: .percent(10), saved: 0),
            .init(pocket: .treats, rule: .remainder, saved: 0)
        ]
        let plan = CashFlowPlan(input)

        let normal = plan.months[0]
        XCTAssertTrue(normal.setAsides.isEmpty)
        XCTAssertEqual(normal.allocations.map(\.given), [30_000, 20_000, 7_000, 63_000])
        XCTAssertEqual(normal.freeMoney, 50_000)
        XCTAssertFalse(normal.isTight)

        let rampUp = plan.months[1]
        XCTAssertEqual(rampUp.setAsides.map(\.amount), [20_000])
        XCTAssertEqual(rampUp.setAsides.first?.due, period(3))
        XCTAssertEqual(rampUp.allocations.map(\.given), [30_000, 20_000, 5_000, 45_000])
        XCTAssertEqual(rampUp.freeMoney, 50_000)

        let due = plan.months[3]
        XCTAssertEqual(due.setAsides.first?.reservedBefore, 40_000)
        XCTAssertEqual(due.setAsides.first?.isDue, true)

        let tight = plan.months[4]
        XCTAssertEqual(tight.setAsides.map(\.pocket), [.transportation])
        XCTAssertEqual(tight.allocations.map(\.given), [30_000, 5_000, 0, 0])
        XCTAssertEqual(tight.shortGoals.map(\.pocket), [.japan])
        XCTAssertEqual(tight.shortGoals.first?.asked, 20_000)
        XCTAssertEqual(tight.freeMoney, 50_000)
        XCTAssertEqual(tight.floorShortfall, 0)
        XCTAssertTrue(tight.isTight)

        for month in plan.months {
            XCTAssertEqual(month.income - month.bills - month.setAsideTotal, month.freeMoney + month.goalTotal)
        }
    }

    func testGoalsGiveWayBeforeTheFloorAndBillsNeverDo() {
        var input = CashFlowPlan.Input(months: months([100_000, 60_000], bills: 70_000))
        input.floor = 50_000
        input.goals = [.init(pocket: .emergency, rule: .fixed(30_000), saved: 0)]
        let plan = CashFlowPlan(input)

        XCTAssertEqual(plan.months[0].floorHeld, 30_000)
        XCTAssertEqual(plan.months[0].floorShortfall, 20_000)
        XCTAssertEqual(plan.months[0].goalTotal, 0)
        XCTAssertEqual(plan.months[0].billShortfall, 0)
        XCTAssertEqual(plan.months[1].freeMoney, 0)
        XCTAssertEqual(plan.months[1].billShortfall, 10_000)
    }

    func testReachingATargetPassesTheMoneyDown() {
        var input = CashFlowPlan.Input(months: months([100_000, 100_000]))
        input.goals = [
            .init(pocket: .emergency, rule: .fixed(30_000), saved: 40_000, target: 50_000),
            .init(pocket: .japan, rule: .remainder, saved: 0)
        ]
        let plan = CashFlowPlan(input)

        XCTAssertEqual(plan.months[0].allocations.map(\.given), [10_000, 90_000])
        XCTAssertFalse(plan.months[0].isTight)
        XCTAssertEqual(plan.months[1].allocations.map(\.given), [0, 100_000])
    }

    func testAGoalIsJudgedByItsDeadlineNotByEachMonth() {
        func status(_ incomes: [Int], deadline: Int? = 3) -> CashFlowPlan.GoalStatus? {
            var input = CashFlowPlan.Input(months: months(incomes))
            input.goals = [
                .init(pocket: .emergency, rule: .fixed(30_000), saved: 0),
                .init(pocket: .japan, rule: .fixed(20_000), saved: 200_000, target: 280_000, deadline: deadline)
            ]
            return CashFlowPlan(input).outlook(for: .japan)?.status
        }

        XCTAssertEqual(status([100_000, 100_000, 100_000, 100_000]), .onTrack(reaches: period(3)))
        // One short month leaves $650 of the $800 needed. $250 a month from now makes it up.
        XCTAssertEqual(status([100_000, 35_000, 120_000, 120_000]), .catchingUp(monthly: 25_000))
        XCTAssertEqual(status([40_000, 40_000, 40_000, 40_000]), .needsDecision(shortBy: 40_000))
        XCTAssertEqual(status([100_000, 100_000, 100_000, 100_000], deadline: nil), .noDeadline(reaches: period(3)))
        XCTAssertEqual(status([100_000, 100_000], deadline: nil), .noDeadline(reaches: nil))
        XCTAssertEqual(status([100_000], deadline: -1), .needsDecision(shortBy: 80_000))
    }

    func testMoneyAlreadySavedThisMonthCountsTowardTheGoal() {
        var input = CashFlowPlan.Input(months: months([100_000, 100_000]))
        input.goals = [.init(pocket: .japan, rule: .fixed(20_000), saved: 0, contributed: 50_000, target: 60_000)]
        let plan = CashFlowPlan(input)

        XCTAssertEqual(plan.months[0].allocations.first?.savedAfter, 50_000)
        XCTAssertEqual(plan.months[1].allocations.first?.given, 10_000)
        XCTAssertEqual(plan.outlook(for: .japan)?.saved, 50_000)
    }

    func testSuggestsTheNarrowestWindowThatKeepsTheFloor() {
        var input = CashFlowPlan.Input(months: months([100_000, 100_000, 100_000, 100_000], bills: 40_000))
        input.floor = 50_000
        input.bills = [.init(pocket: .carInsurance,
                             funding: BillFunding(amount: 30_000, firstDue: 2, repeatMonths: nil, strategy: .payWhenDue))]
        let plan = CashFlowPlan(input)

        XCTAssertEqual(plan.months[2].floorShortfall, 20_000)
        // Two months of $150 would put both under the floor. Three months of $100 fits.
        XCTAssertEqual(plan.suggestions, [.init(pocket: .carInsurance, month: period(2), strategy: .window(months: 3))])

        input.bills[0].funding.strategy = .window(months: 3)
        XCTAssertTrue(CashFlowPlan(input).suggestions.isEmpty)
        XCTAssertTrue(CashFlowPlan(input).months.allSatisfy { $0.floorShortfall == 0 })
    }

    func testNoSuggestionWhenNoWindowFits() {
        var input = CashFlowPlan.Input(months: months([100_000, 100_000], bills: 60_000))
        input.floor = 50_000
        input.bills = [.init(pocket: .carInsurance,
                             funding: BillFunding(amount: 30_000, firstDue: 1, repeatMonths: nil, strategy: .payWhenDue))]

        XCTAssertTrue(CashFlowPlan(input).suggestions.isEmpty)
    }
}
