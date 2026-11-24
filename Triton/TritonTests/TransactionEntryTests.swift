import SwiftData
import XCTest
@testable import Triton

@MainActor
final class TransactionEntryTests: XCTestCase {
    func testPurchaseAndDepositShareSearchFiltersAndSignedSorting() throws {
        let budget = Budget.inMemory()
        let entries = budget.transactionEntries
        let debit = try XCTUnwrap(entries.first { $0.title == "November rent" })
        let credit = try XCTUnwrap(entries.first { $0.title == "Paychecks" })
        let entriesUnderTest = [debit, credit]
        let accountNames = Dictionary(uniqueKeysWithValues: budget.accounts.map { ($0.id, $0.name) })
        XCTAssertEqual(debit.accessibleAmount, "-$1,600 debit")
        XCTAssertEqual(credit.accessibleAmount, "+$1,600 credit")
        XCTAssertTrue(credit.matchesSearch("paychecks", accountNames: accountNames))
        XCTAssertTrue(credit.matchesSearch("income", accountNames: accountNames))
        XCTAssertTrue(credit.matchesSearch("checking", accountNames: accountNames))
        XCTAssertTrue(debit.matchesSearch("rent", accountNames: accountNames))
        XCTAssertFalse(debit.matchesSearch("paychecks", accountNames: accountNames))
        XCTAssertTrue(entriesUnderTest.allSatisfy { $0.matches(account: BankAccount.manualID, minimum: 160_000) })
        XCTAssertFalse(entriesUnderTest.contains { $0.matches(account: BankAccount.rosieCreditCardID) })
        XCTAssertFalse(credit.matches(from: debit.date, through: debit.date))
        XCTAssertTrue(debit.matches(from: debit.date, through: debit.date, maximum: 160_000))
        XCTAssertFalse(debit.matches(maximum: 159_999))
        XCTAssertEqual(TransactionSortColumn.amount.sorted(entriesUnderTest, order: .reverse, accountNames: accountNames)
            .map(\.id), [credit.id, debit.id])
        XCTAssertEqual(TransactionSortColumn.date.sorted(entriesUnderTest, order: .forward, accountNames: accountNames)
            .map(\.id), [debit.id, credit.id])
    }

    func testDepositEditMovesExistingCreditAndRefreshesReviewAndAccountHistory() throws {
        let december = Calendar(identifier: .gregorian).date(byAdding: .month, value: 1, to: Budget.sampleDate)!
        let container = try TritonSchema.container(inMemory: true)
        let budget = try Budget(container: container, legacyDefaults: nil, referenceDate: december)
        budget.selectMonth(Budget.sampleDate)
        let november = budget.month
        let purchases = budget.purchases
        let initialAvailable = budget.available
        let initialPaychecks = budget.progress(.paychecks)
        var receipt = try XCTUnwrap(budget.receipts(for: .paychecks).first)
        let id = receipt.id
        let reviewed = budget.reviewTotals(for: november)
        XCTAssertTrue(budget.closeMonth(november, reviewing: reviewed))
        let rowCount = try container.mainContext.fetchCount(FetchDescriptor<BankTransaction>())

        receipt.accountID = BankAccount.rosieSavingID
        receipt.cents += 5_000
        receipt.date = budget.monthStart
        XCTAssertTrue(budget.save(receipt))
        XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<BankTransaction>()), rowCount)
        let credits = budget.transactionEntries.filter { $0.id == id }
        let edited = try XCTUnwrap(credits.first)
        XCTAssertEqual(credits.count, 1)
        XCTAssertEqual(edited.signedCents, 165_000)
        XCTAssertTrue(edited.matches(account: BankAccount.rosieSavingID, from: budget.monthStart, through: budget.monthStart))
        XCTAssertFalse(edited.matches(account: BankAccount.manualID))
        XCTAssertEqual(budget.accounts.first { $0.id == BankAccount.rosieSavingID }?.transactions.map(\.id), [id])
        XCTAssertEqual(budget.available, initialAvailable + 5_000)
        XCTAssertEqual(budget.progress(.paychecks), initialPaychecks + 5_000)
        XCTAssertEqual(budget.reviewTotals(for: november).income.actual, reviewed.income.actual + 5_000)
        XCTAssertEqual(november.reviewedTotals, reviewed)
        XCTAssertEqual(budget.purchases, purchases)

        XCTAssertTrue(budget.deleteIncome(id))
        XCTAssertFalse(budget.transactionEntries.contains { $0.id == id })
        XCTAssertEqual(budget.accounts.first { $0.id == BankAccount.rosieSavingID }?.transactions.count, 0)
        XCTAssertEqual(budget.available, initialAvailable - 160_000)
        XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<BankTransaction>()), rowCount - 1)
        XCTAssertEqual(budget.purchases, purchases)
    }
}
