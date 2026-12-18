import SwiftData
import XCTest
@testable import Triton

@MainActor
final class SampleHouseholdTests: XCTestCase {
    func testSwitchingYearKeepsTheMonthWhenAvailableAndOtherwiseUsesTheLatestMonth() throws {
        let calendar = Calendar(identifier: .gregorian)
        let container = try TritonSchema.container(inMemory: true)
        func insertMonth(year: Int, month: Int) throws -> Date {
            let start = try XCTUnwrap(calendar.date(from: DateComponents(year: year, month: month, day: 1)))
            container.mainContext.insert(BudgetMonth(start: start, available: 0))
            return start
        }
        let october2024 = try insertMonth(year: 2024, month: 10)
        let august2025 = try insertMonth(year: 2025, month: 8)
        let november2025 = try insertMonth(year: 2025, month: 11)
        let november2026 = try insertMonth(year: 2026, month: 11)
        try container.mainContext.save()

        let budget = try Budget(container: container, legacyDefaults: nil, referenceDate: november2026)
        XCTAssertEqual(budget.years, [2027, 2026, 2025, 2024])
        XCTAssertEqual(budget.monthStart, november2026)
        budget.selectYear(2025)
        XCTAssertEqual(budget.monthStart, november2025)
        XCTAssertEqual(budget.monthsInSelectedYear, [august2025, november2025])
        budget.selectYear(2024)
        XCTAssertEqual(budget.monthStart, october2024)
        XCTAssertEqual(budget.monthsInSelectedYear, [october2024])
        XCTAssertEqual(Array(budget.monthStarts.prefix(4)), [october2024, august2025, november2025, november2026])
    }

    func testPlanningPagesCrossTheYearBoundaryAndStopAfterThreeMonths() throws {
        let calendar = Calendar(identifier: .gregorian)
        let budget = Budget.inMemory(sampleHousehold: true)
        let november = budget.monthStart
        let planningMonths = try (1...3).map { offset in
            try XCTUnwrap(calendar.date(byAdding: .month, value: offset, to: november))
        }
        XCTAssertFalse(budget.isPlanning(november))
        XCTAssertEqual(budget.monthStarts.filter(budget.isPlanning), planningMonths)

        let january = planningMonths[1]
        budget.selectMonth(january)
        XCTAssertTrue(budget.isPlanning(budget.monthStart))
        XCTAssertEqual(budget.year, 2027)
        XCTAssertEqual(budget.monthStarts.last, planningMonths.last)
        XCTAssertTrue(budget.purchases.isEmpty)
        XCTAssertTrue(budget.changePlan(to: 75_000, for: .paychecks))

        let march = try XCTUnwrap(calendar.date(byAdding: .month, value: 4, to: november))
        budget.selectMonth(march)
        XCTAssertEqual(budget.monthStart, january)

        let reopened = try Budget(container: budget.container, legacyDefaults: nil, referenceDate: january)
        XCTAssertEqual(reopened.monthStart, january)
        XCTAssertFalse(reopened.isPlanning(january))
        XCTAssertEqual(reopened.planned(.paychecks), 75_000)
    }

    func testFourMonthsHaveSeparateLedgersAndExpectedSpending() throws {
        let budget = Budget.inMemory(sampleHousehold: true)
        let calendar = Calendar(identifier: .gregorian)
        let starts = budget.monthStarts.filter { !budget.isPlanning($0) }
        XCTAssertEqual(starts.map { calendar.component(.month, from: $0) }, [8, 9, 10, 11])
        XCTAssertEqual(starts.map { calendar.component(.year, from: $0) }, [2026, 2026, 2026, 2026])
        XCTAssertEqual(budget.monthStart, starts.last)

        let expectedSpending = [408_862, 439_558, 412_257, 429_709]
        let expectedSavingsActivity = [10_000, 10_000, 20_000, 25_000]
        let expectedEmergencyBalances = [275_000, 280_000, 285_000, 290_000]
        let expectedCategories: [String: Pocket] = [
            "Rent": .housing, "Phone bill": .phoneBill, "Internet": .utilities, "Utilities": .utilities,
            "Car insurance": .carInsurance, "Gas": .gas, "Groceries": .groceries,
            "Car payment": .transportation, "Car repair": .transportation, "Public transit": .transportation,
            "Entertainment": .dates, "Coffee": .treats, "Video games": .videoGames,
            "Bar": .barsAndRestaurants, "Restaurant": .barsAndRestaurants, "Takeout": .barsAndRestaurants
        ]
        for (index, (start, spending)) in zip(starts, expectedSpending).enumerated() {
            budget.selectMonth(start)
            let budgetPockets = Pocket.builtIns.filter { $0.group != .income }
            let spendingPockets = budgetPockets.filter { $0.group.isSpending }
            XCTAssertEqual(budgetPockets.reduce(budget.available) { $0 + budget.planned($1) }, 420_000)
            XCTAssertEqual(spendingPockets.reduce(0) { $0 + budget.progress($1) }, spending)
            XCTAssertEqual(budget.purchases.reduce(0) { $0 + $1.cents }, spending)
            XCTAssertTrue(budget.purchases.allSatisfy { calendar.isDate($0.date, equalTo: start, toGranularity: .month) })
            XCTAssertEqual(budget.progress(.paychecks), 420_000)
            let paychecks = budget.receipts(for: .paychecks).sorted { $0.date < $1.date }
            XCTAssertEqual(paychecks.map { calendar.component(.day, from: $0.date) }, [1, 15])
            XCTAssertEqual(paychecks.map(\.cents), [210_000, 210_000])
            XCTAssertTrue(paychecks.allSatisfy { $0.accountID == BankAccount.manualID })
            let entries = budget.transactionEntries
            let credits = entries.filter(\.isCredit)
            XCTAssertEqual(Set(credits.map(\.id)), Set(paychecks.map(\.id)))
            let postings = TransactionEntry.entriesForDisplay(entries, account: nil, groupedByAccount: true)
            XCTAssertEqual(Set(postings.map(\.accountID)), Set(budget.accounts.map(\.id)))
            let creditCard = postings.filter { $0.affectsSpending && $0.accountID == BankAccount.rosieCreditCardID }
            XCTAssertEqual(Set(creditCard.map(\.title)), ["Neighborhood Fitness", "Netflix"])
            XCTAssertTrue(creditCard.allSatisfy { !$0.isCredit })
            let saving = postings.filter { $0.accountID == BankAccount.rosieSavingID }
            XCTAssertEqual(saving.reduce(0) { $0 + $1.signedCents }, expectedSavingsActivity[index])
            XCTAssertEqual(saving.filter(\.affectsSpending).map(\.title), index == 1 ? ["Riverside Auto Repair"] : [])
            let emergency = try XCTUnwrap(budget.month.envelope(.emergency))
            let contribution = index == 0 ? 0 : 5_000
            let transfers = saving.filter { $0.isTransfer && $0.signedCents == 5_000 }
            XCTAssertEqual(transfers.map { calendar.component(.day, from: $0.date) }, index == 0 ? [] : [15])
            XCTAssertEqual(transfers.map(\.displayTitle), index == 0 ? [] : ["Transfer (Emergency fund)"])
            XCTAssertEqual(emergency.planned, contribution)
            XCTAssertEqual(emergency.contributed, contribution)
            XCTAssertEqual(emergency.openingBalance + emergency.contributed, expectedEmergencyBalances[index])
            let recurringCarBills = postings.filter { ["Community Credit Union", "Evergreen Insurance"].contains($0.title) }
            XCTAssertEqual(recurringCarBills.map(\.accountID), [BankAccount.manualID, BankAccount.manualID])
            let mapped = budget.purchases.filter { expectedCategories[$0.category] != nil }
            XCTAssertTrue(mapped.allSatisfy { expectedCategories[$0.category] == $0.pocket })
            XCTAssertEqual(Set(budget.purchases.map(\.pocket)), Set(spendingPockets))
        }
        XCTAssertEqual(budget.planned(.japan), 2_500)
        XCTAssertEqual(budget.progress(.japan), 2_500)

        var purchase = try XCTUnwrap(budget.purchases.first)
        purchase.notes = "November follow-up"
        XCTAssertTrue(budget.editTransaction(purchase))
        XCTAssertTrue(budget.canUndoTransaction)

        let august = try XCTUnwrap(starts.first)
        budget.selectMonth(august)
        XCTAssertFalse(budget.canUndoTransaction)
        XCTAssertNil(budget.purchase(withID: purchase.id))
        XCTAssertFalse(budget.save(purchase))

        let november = try XCTUnwrap(starts.last)
        budget.selectMonth(november)
        XCTAssertEqual(budget.purchase(withID: purchase.id)?.notes, "November follow-up")
        XCTAssertTrue(budget.canUndoTransaction)
        budget.undoTransaction()
        XCTAssertNil(budget.purchase(withID: purchase.id)?.notes)
        XCTAssertEqual(budget.balance(.groceries), -3_526)
        XCTAssertEqual(budget.balance(.dates), 1_500)
        XCTAssertEqual(budget.balance(.barsAndRestaurants), -3_055)
    }

    func testTransactionPagesUseTheirOwnLedgersAndExcludeFutureMonths() throws {
        let budget = Budget.inMemory(sampleHousehold: true)
        let latest = budget.month
        XCTAssertEqual(budget.transactionMonths.last?.periodKey, latest.periodKey)
        XCTAssertGreaterThan(budget.months.count, budget.transactionMonths.count)
        XCTAssertEqual(budget.years(in: budget.transactionMonths), [2026])
        let september = try XCTUnwrap(budget.transactionMonths.first { BudgetPeriod.utc.component(.month, from: $0.periodKey) == 9 })
        let entries = budget.transactionEntries(for: september)
        XCTAssertTrue(entries.contains { $0.title == "Riverside Auto Repair" })
        XCTAssertTrue(entries.allSatisfy { BudgetPeriod.key(for: $0.date) == september.periodKey })
        XCTAssertEqual(entries.filter(\.isTransfer).map(\.cents).sorted(), [5_000, 30_000])
        XCTAssertTrue(budget.month === latest)
    }

    func testSampleHouseholdIncludesNovemberCardPaymentAndSavingsTransfer() throws {
        let budget = Budget.inMemory(sampleHousehold: true)
        let transfers = budget.transactionEntries.filter(\.isTransfer)
        XCTAssertEqual(transfers.count, 3)
        let payment = try XCTUnwrap(transfers.first { $0.displayTitle == "Credit card payment" })
        XCTAssertEqual(payment.date, Budget.november(21))
        XCTAssertEqual(payment.amount, "$500")
        let savings = try XCTUnwrap(transfers.first { $0.displayTitle == "Transfer" && $0.cents == 20_000 })
        XCTAssertEqual(savings.date, Budget.november(15))
        XCTAssertEqual(savings.amount, "$200")
        XCTAssertTrue(transfers.allSatisfy { !$0.affectsSpending })

        let rows = TransactionEntry.entriesForDisplay(budget.transactionEntries, account: nil, groupedByAccount: true)
            .filter(\.isTransfer)
        XCTAssertEqual(Set(rows.filter { $0.accountID == BankAccount.manualID }.map(\.signedCents)), [-50_000, -20_000, -5_000])
        XCTAssertEqual(rows.first { $0.accountID == BankAccount.rosieCreditCardID }?.signedCents, 50_000)
        XCTAssertEqual(Set(rows.filter { $0.accountID == BankAccount.rosieSavingID }.map(\.signedCents)), [20_000, 5_000])

        let reopened = try Budget(container: budget.container, legacyDefaults: nil,
                                  sampleHousehold: true, referenceDate: Budget.sampleDate)
        let reopenedTransfers = reopened.transactionEntries.filter(\.isTransfer)
        XCTAssertEqual(reopenedTransfers.count, transfers.count)
        XCTAssertEqual(Set(reopenedTransfers.map(\.id)), Set(transfers.map(\.id)))
    }
}
