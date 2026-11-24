import SwiftData
import XCTest
@testable import Triton

@MainActor
final class AccountTransferTests: XCTestCase {
    private func payment() -> AccountTransfer {
        AccountTransfer(fromAccountID: BankAccount.manualID, toAccountID: BankAccount.rosieCreditCardID,
                        cents: 50_000, date: Budget.sampleDate)
    }

    private func display(_ budget: Budget, account: UUID? = nil, groupedByAccount: Bool = false) -> [TransactionEntry] {
        TransactionEntry.entriesForDisplay(budget.transactionEntries, account: account, groupedByAccount: groupedByAccount)
            .filter(\.isTransfer)
    }

    func testOldStoreReopensAndShowsOnePaymentWithTwoSignedAccountPostings() throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "budget.store")
        let transfer = payment()
        let oldSchema = Schema([BankAccount.self, BankTransaction.self, BudgetMonth.self, EnvelopePlan.self])
        let config = ModelConfiguration(schema: oldSchema, url: url, cloudKitDatabase: .none)
        let purchases: [Purchase]
        let paychecks: [IncomeReceipt]
        do {
            let container = try ModelContainer(for: oldSchema, configurations: [config])
            let previous = try Budget(container: container, legacyDefaults: nil, referenceDate: Budget.sampleDate)
            purchases = previous.purchases
            paychecks = previous.receipts(for: .paychecks)
        }
        do {
            let opened = try Budget(container: TritonSchema.container(url: url), legacyDefaults: nil,
                                    referenceDate: Budget.sampleDate)
            XCTAssertEqual(opened.save(transfer), .saved)
        }
        let budget = try Budget(container: TritonSchema.container(url: url), legacyDefaults: nil,
                                referenceDate: Budget.sampleDate)
        XCTAssertEqual(budget.purchases.sorted { $0.id.uuidString < $1.id.uuidString },
                       purchases.sorted { $0.id.uuidString < $1.id.uuidString })
        XCTAssertEqual(budget.receipts(for: .paychecks), paychecks)
        XCTAssertEqual(try budget.container.mainContext.fetchCount(FetchDescriptor<BankTransfer>()), 1)

        let accountNames = Dictionary(uniqueKeysWithValues: budget.accounts.map { ($0.id, $0.name) })
        let checkingName = try XCTUnwrap(accountNames[transfer.fromAccountID])
        let cardName = try XCTUnwrap(accountNames[transfer.toAccountID])
        let all = display(budget)
        XCTAssertEqual(all.map(\.id), [transfer.id])
        let payment = try XCTUnwrap(all.first)
        XCTAssertEqual(payment.displayTitle, "Credit card payment")
        XCTAssertEqual(payment.accessibleAmount, "$500")
        XCTAssertEqual(payment.subtitle(accountNames: accountNames), "\(checkingName) → \(cardName)")
        XCTAssertEqual(payment.signedCents, 0)
        XCTAssertNil(payment.pocket)
        XCTAssertFalse(payment.isIncome)
        XCTAssertFalse(payment.affectsSpending)

        let scopedChecking = display(budget, account: transfer.fromAccountID)
        let scopedCard = display(budget, account: transfer.toAccountID)
        XCTAssertEqual(scopedChecking.map(\.accessibleAmount), ["-$500 debit"])
        XCTAssertEqual(scopedCard.map(\.accessibleAmount), ["+$500 credit"])
        XCTAssertEqual(scopedChecking.first?.subtitle(accountNames: accountNames), "To \(cardName)")
        XCTAssertEqual(scopedCard.first?.subtitle(accountNames: accountNames), "From \(checkingName)")
        XCTAssertTrue(display(budget, account: BankAccount.rosieSavingID).isEmpty)

        let grouped = display(budget, groupedByAccount: true)
        XCTAssertEqual(Set(grouped.map(\.accountID)), [transfer.fromAccountID, transfer.toAccountID])
        XCTAssertEqual(Set(grouped.map(\.rowID)).count, 2)
        XCTAssertEqual(Set(grouped.map(\.id)), [transfer.id])
        XCTAssertEqual(grouped.map(\.signedCents).reduce(0, +), 0)
        for row in grouped {
            XCTAssertTrue(row.matchesSearch("checking", accountNames: accountNames))
            XCTAssertTrue(row.matchesSearch("credit card", accountNames: accountNames))
            XCTAssertTrue(row.matchesSearch("transfer", accountNames: accountNames))
            XCTAssertTrue(row.matches(from: transfer.date, through: transfer.date, minimum: 50_000, maximum: 50_000))
            XCTAssertFalse(row.matches(maximum: 49_999))
        }
        XCTAssertEqual(TransactionSortColumn.amount.sorted(grouped, order: .forward, accountNames: accountNames)
            .map(\.signedCents), [-50_000, 50_000])
    }

    func testEditsAndDeletionApplyToBothSidesAndUndoAsOneOperation() throws {
        let calendar = Calendar(identifier: .gregorian)
        let december = try XCTUnwrap(calendar.date(byAdding: .month, value: 1, to: Budget.sampleDate))
        let budget = try Budget(container: TritonSchema.container(inMemory: true), legacyDefaults: nil,
                                referenceDate: december)
        budget.selectMonth(Budget.sampleDate)
        let original = payment()
        XCTAssertEqual(budget.save(original), .saved)
        budget.undoTransaction()
        XCTAssertTrue(display(budget).isEmpty)
        budget.redoTransaction()
        XCTAssertEqual(display(budget).map(\.id), [original.id])

        var edited = original
        edited.toAccountID = BankAccount.rosieSavingID
        edited.cents = 31_025
        edited.date = december
        edited.pocket = .emergency
        XCTAssertEqual(budget.save(edited), .saved)
        XCTAssertTrue(display(budget, groupedByAccount: true).isEmpty)
        budget.undoTransaction()
        XCTAssertEqual(display(budget, account: original.toAccountID).map(\.signedCents), [50_000])
        budget.redoTransaction()

        budget.selectMonth(december)
        XCTAssertEqual(display(budget).map(\.displayTitle), ["Transfer (Emergency fund)"])
        XCTAssertEqual(display(budget, groupedByAccount: true).map(\.pocket), [.emergency, .emergency])
        XCTAssertTrue(display(budget).first?.matchesSearch("emergency fund", accountNames: [:]) == true)
        XCTAssertEqual(display(budget, account: edited.fromAccountID).map(\.signedCents), [-31_025])
        XCTAssertEqual(display(budget, account: edited.toAccountID).map(\.signedCents), [31_025])
        XCTAssertTrue(display(budget, account: original.toAccountID).isEmpty)
        XCTAssertEqual(try ModelContext(budget.container).fetch(FetchDescriptor<BankTransfer>()).map(\.transfer), [edited])
        XCTAssertTrue(budget.deleteTransfer(edited.id))
        XCTAssertTrue(display(budget, groupedByAccount: true).isEmpty)
        budget.undoTransaction()
        XCTAssertEqual(display(budget, groupedByAccount: true).map(\.signedCents), [-31_025, 31_025])
        budget.redoTransaction()
        XCTAssertEqual(try ModelContext(budget.container).fetchCount(FetchDescriptor<BankTransfer>()), 0)
    }

    func testValidationAndDuplicateConfirmationKeepOnePostingPerSide() throws {
        let budget = Budget.inMemory()
        let original = payment()
        var transfer = original
        transfer.cents = 0
        XCTAssertEqual(budget.save(transfer), .invalid)
        transfer.cents = -50_000
        XCTAssertEqual(budget.save(transfer), .invalid)
        transfer = original
        transfer.toAccountID = transfer.fromAccountID
        XCTAssertEqual(budget.save(transfer), .invalid)
        transfer.toAccountID = UUID()
        XCTAssertEqual(budget.save(transfer), .invalid)
        transfer = original
        transfer.fromAccountID = UUID()
        XCTAssertEqual(budget.save(transfer), .invalid)
        transfer = original
        transfer.date = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: transfer.date))
        XCTAssertEqual(budget.save(transfer), .invalid)
        XCTAssertTrue(display(budget).isEmpty)
        XCTAssertFalse(budget.canUndoTransaction)

        XCTAssertEqual(budget.save(original), .saved)
        XCTAssertEqual(budget.save(original), .saved)
        transfer = original
        transfer.id = UUID()
        XCTAssertEqual(budget.save(transfer), .duplicate)
        XCTAssertEqual(display(budget).map(\.id), [original.id])
        XCTAssertEqual(budget.save(transfer, allowingDuplicate: true), .saved)
        XCTAssertEqual(Set(display(budget).map(\.id)), [original.id, transfer.id])
        XCTAssertEqual(display(budget, account: original.fromAccountID).count, 2)
        XCTAssertEqual(display(budget, account: original.toAccountID).count, 2)
    }

    func testCardPaymentAndSavingsTransferLeavePlanAndConfirmedRolloverUnchanged() throws {
        let december = try XCTUnwrap(Calendar.current.date(byAdding: .month, value: 1, to: Budget.sampleDate))
        let budget = try Budget(container: TritonSchema.container(inMemory: true), legacyDefaults: nil,
                                sampleHousehold: true, referenceDate: december)
        let nextMonth = budget.month
        budget.selectMonth(Budget.sampleDate)
        let month = budget.month
        let purchase = try XCTUnwrap(budget.purchases.first { $0.accountID == BankAccount.rosieCreditCardID })
        let spending = budget.progress(purchase.pocket)
        let savings = budget.progress(.japan)
        let available = budget.available
        let transferCount = budget.transactionEntries.filter(\.isTransfer).count
        let reviewed = budget.reviewTotals(for: month)
        XCTAssertTrue(budget.closeMonth(month, reviewing: reviewed))
        let rollover = budget.rolloverStatus(for: nextMonth)

        var cardPayment = payment()
        cardPayment.date = Budget.november(22)
        XCTAssertEqual(budget.save(cardPayment), .saved)
        let depositToSavings = AccountTransfer(fromAccountID: BankAccount.manualID, toAccountID: BankAccount.rosieSavingID,
                                               cents: 20_000, date: Budget.sampleDate, pocket: .japan)
        XCTAssertEqual(budget.save(depositToSavings), .saved)
        XCTAssertEqual(budget.transactionEntries.filter(\.isTransfer).count, transferCount + 2)
        XCTAssertEqual(budget.purchase(withID: purchase.id), purchase)
        XCTAssertEqual(budget.progress(purchase.pocket), spending)
        XCTAssertEqual(budget.progress(.japan), savings)
        XCTAssertEqual(budget.available, available)
        XCTAssertEqual(budget.reviewTotals(for: month), reviewed)
        XCTAssertEqual(month.reviewedTotals, reviewed)
        XCTAssertEqual(budget.rolloverStatus(for: nextMonth), rollover)
    }
}
