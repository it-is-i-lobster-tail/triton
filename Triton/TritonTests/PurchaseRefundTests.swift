import SwiftData
import XCTest
@testable import Triton

@MainActor
final class PurchaseRefundTests: XCTestCase {
    private func date(_ month: Int, _ day: Int = 1, year: Int = 2026) -> Date {
        Calendar(identifier: .gregorian).date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    func testPartialRefundReducesSpendingAndKeepsOneLinkedAccountCredit() throws {
        let budget = Budget.inMemory()
        let originalSpending = budget.progress(.groceries)
        let available = budget.available
        let income = budget.reviewTotals(for: budget.month).income
        var purchase = Purchase(merchant: "Market", cents: 10_000, category: "Groceries", pocket: .groceries,
                                date: date(11, 4), accountID: BankAccount.manualID)
        XCTAssertTrue(budget.save(purchase))
        let refund = PurchaseRefund(purchaseID: purchase.id, cents: 2_000, date: date(11, 8),
                                    accountID: BankAccount.rosieCreditCardID)
        XCTAssertEqual(budget.save(refund), .saved)
        XCTAssertEqual(budget.save(refund), .saved)
        XCTAssertEqual(budget.linkedRefunds(for: purchase.id), [refund])
        XCTAssertEqual(budget.originalPurchase(for: refund), purchase)
        XCTAssertEqual(budget.progress(.groceries), originalSpending + 8_000)
        XCTAssertEqual(budget.available, available)
        XCTAssertEqual(budget.reviewTotals(for: budget.month).income, income)
        XCTAssertFalse(budget.purchases.contains { $0.id == refund.id })
        XCTAssertNil(budget.purchase(withID: refund.id))
        XCTAssertTrue(budget.receipts(for: .groceries).isEmpty)

        let credit = try XCTUnwrap(budget.transactionEntries.first { $0.id == refund.id })
        XCTAssertEqual(credit.accessibleAmount, "+$20 credit")
        XCTAssertEqual(credit.displayTitle, "Refund · Market")
        XCTAssertTrue(credit.matches(account: BankAccount.rosieCreditCardID))
        XCTAssertFalse(credit.matches(account: BankAccount.manualID))
        XCTAssertEqual(budget.accounts.first { $0.id == refund.accountID }?.transactions.map(\.id), [refund.id])

        var second = refund
        second.id = UUID()
        XCTAssertEqual(budget.save(second), .duplicate)
        XCTAssertEqual(budget.save(second, allowingDuplicate: true), .saved)
        XCTAssertEqual(Set(budget.linkedRefunds(for: purchase.id).map(\.id)), [refund.id, second.id])
        XCTAssertFalse(budget.deletePurchase(purchase.id))
        purchase.cents = 3_999
        XCTAssertFalse(budget.save(purchase))
        purchase.cents = 10_000
        purchase.pocket = .treats
        XCTAssertFalse(budget.save(purchase))
        var overLimit = second
        overLimit.cents = 8_001
        XCTAssertEqual(budget.save(overLimit), .invalid)

        XCTAssertTrue(budget.deleteRefund(second.id))
        XCTAssertEqual(budget.progress(.groceries), originalSpending + 8_000)
        budget.undoTransaction()
        XCTAssertEqual(budget.progress(.groceries), originalSpending + 6_000)
        budget.redoTransaction()
        XCTAssertEqual(budget.linkedRefunds(for: purchase.id), [refund])
        XCTAssertEqual(budget.progress(.groceries), originalSpending + 8_000)
    }

    func testCrossMonthRefundAndDateEditOnlyChangeTheReceivingMonth() throws {
        let budget = try Budget(container: TritonSchema.container(inMemory: true), legacyDefaults: nil,
                                sampleHousehold: true, referenceDate: date(12, 20))
        budget.selectMonth(date(10))
        let october = budget.month
        let purchase = Purchase(merchant: "Market", cents: 10_000, category: "Groceries", pocket: .groceries,
                                date: date(10, 12), accountID: BankAccount.manualID)
        XCTAssertTrue(budget.save(purchase))
        let closedOctober = budget.reviewTotals(for: october)
        XCTAssertTrue(budget.closeMonth(october, reviewing: closedOctober))

        budget.selectMonth(date(11))
        let november = budget.month
        let closedNovember = budget.reviewTotals(for: november)
        let novemberSpending = budget.progress(.groceries)
        XCTAssertTrue(budget.closeMonth(november, reviewing: closedNovember))
        budget.selectMonth(date(10))
        var refund = PurchaseRefund(purchaseID: purchase.id, cents: 2_000, date: date(11, 8), accountID: purchase.accountID)
        XCTAssertEqual(budget.save(refund), .saved)
        XCTAssertFalse(budget.transactionEntries.contains { $0.id == refund.id })
        XCTAssertEqual(october.reviewedTotals, budget.reviewTotals(for: october))
        XCTAssertEqual(budget.reviewTotals(for: november).expenses.actual, closedNovember.expenses.actual - 2_000)
        XCTAssertEqual(budget.reviewTotals(for: november).income, closedNovember.income)
        XCTAssertNotEqual(november.reviewedTotals, budget.reviewTotals(for: november))

        budget.selectMonth(date(11))
        XCTAssertEqual(budget.progress(.groceries), novemberSpending - 2_000)
        XCTAssertTrue(budget.transactionEntries.contains { $0.id == refund.id })
        refund.date = date(12, 7)
        refund.accountID = BankAccount.rosieSavingID
        refund.cents = 2_500
        XCTAssertEqual(budget.save(refund), .saved)
        XCTAssertEqual(november.reviewedTotals, budget.reviewTotals(for: november))
        XCTAssertFalse(budget.transactionEntries.contains { $0.id == refund.id })
        budget.undoTransaction()
        XCTAssertEqual(budget.progress(.groceries), novemberSpending - 2_000)
        budget.redoTransaction()
        budget.selectMonth(date(12))
        XCTAssertEqual(budget.progress(.groceries), -2_500)
        XCTAssertEqual(budget.reviewTotals(for: budget.month).expenses.actual, -2_500)
        XCTAssertEqual(budget.reviewTotals(for: budget.month).income.actual, 0)
        XCTAssertEqual(budget.linkedRefunds(for: purchase.id), [refund])
        XCTAssertEqual(budget.originalPurchase(for: refund), purchase)
    }

    func testLegacyStoreKeepsOriginalAccountLinkAndPersistsRefundInMissingMonth() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "household.store")
        let ids = (0..<4).map { _ in UUID() }
        let november = date(11)
        let december = date(12)
        let january = date(1, year: 2027)
        try LegacyStoreFixture.write(url: url, starts: [november], ids: ids)
        let refund = PurchaseRefund(purchaseID: ids[0], cents: 4, date: december, accountID: ids[0])
        do {
            let budget = try Budget(container: TritonSchema.container(url: url), legacyDefaults: nil, referenceDate: january)
            budget.selectMonth(november)
            let purchase = try XCTUnwrap(budget.purchase(withID: ids[0]))
            XCTAssertEqual(purchase.accountID, refund.accountID)
            XCTAssertFalse(budget.months.contains { $0.periodKey == BudgetPeriod.key(for: december) })
            XCTAssertEqual(budget.save(refund), .saved)
        }
        let fresh = try Budget(container: TritonSchema.container(url: url), legacyDefaults: nil, referenceDate: january)
        fresh.selectMonth(december)
        XCTAssertEqual(fresh.transactionEntries.map(\.id), [refund.id])
        XCTAssertEqual(fresh.month.spent(.japan), -4)
        XCTAssertEqual(fresh.balance(.japan), 4)
        XCTAssertEqual(fresh.progress(.japan), 0)
        XCTAssertEqual(fresh.originalPurchase(for: refund)?.notes, "note 0")
        XCTAssertEqual(Set(fresh.accounts.first { $0.id == refund.accountID }?.transactions.map(\.id) ?? []),
                       [ids[0], ids[2], refund.id])
    }
}
