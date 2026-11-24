import SwiftData
import XCTest
@testable import Triton

@MainActor
final class BankAccountTests: XCTestCase {
    func testLegacyLedgerImportsOnceWithoutReplacingSavedData() throws {
        let suite = "TritonMigration-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let directory = URL.temporaryDirectory.appending(path: suite)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "budget.store")
        let purchaseID = UUID()
        let fixture: [String: Any] = [
            "available": 12345, "monthlyPlans": ["groceries", 50000], "savings": [],
            "purchases": [["id": purchaseID.uuidString, "merchant": "Market", "pocket": "groceries",
                           "category": "Food", "date": Budget.sampleDate.timeIntervalSinceReferenceDate,
                           "cents": 1550, "notes": "Keep this note"]],
            "receipts": []
        ]
        let data = try JSONSerialization.data(withJSONObject: fixture)
        defaults.set(data, forKey: "novemberSampleBudget.v1")
        do {
            let migrated = try Budget(container: TritonSchema.container(url: url), legacyDefaults: defaults, referenceDate: Budget.sampleDate)
            XCTAssertEqual(migrated.accounts.count, 3)
            let checking = try XCTUnwrap(migrated.accounts.first { $0.id == BankAccount.manualID })
            XCTAssertEqual(checking.name, "Bank of Rosie Checking")
            XCTAssertEqual(checking.kind, .checking)
            XCTAssertEqual(checking.transactions.map(\.id), [purchaseID])
            let saving = try XCTUnwrap(migrated.accounts.first { $0.id == BankAccount.rosieSavingID })
            XCTAssertEqual(saving.name, "Bank of Rosie Saving")
            XCTAssertEqual(saving.kind, .savings)
            let card = try XCTUnwrap(migrated.accounts.first { $0.id == BankAccount.rosieCreditCardID })
            XCTAssertEqual(card.name, "Bank of Rosie Credit Card")
            XCTAssertEqual(card.kind, .creditCard)
            XCTAssertTrue(migrated.save(BankAccount(id: checking.id, name: "Daily checking",
                                                    institution: checking.institution, kind: checking.kind)))
            XCTAssertEqual(migrated.available, 12345)
            XCTAssertEqual(migrated.purchase(withID: purchaseID)?.notes, "Keep this note")
            XCTAssertEqual(migrated.purchase(withID: purchaseID)?.accountID, BankAccount.manualID)
            XCTAssertEqual(migrated.planned(.groceries), 50000)
            XCTAssertTrue(migrated.changePlan(to: 51000, for: .groceries))
        }
        let reopened = try Budget(container: TritonSchema.container(url: url), legacyDefaults: defaults, referenceDate: Budget.sampleDate)
        XCTAssertEqual(reopened.accounts.count, 3)
        XCTAssertEqual(reopened.accounts.first { $0.id == BankAccount.manualID }?.name, "Daily checking")
        XCTAssertEqual(reopened.purchase(withID: purchaseID)?.accountID, BankAccount.manualID)
        XCTAssertEqual(reopened.purchases.count, 1)
        XCTAssertEqual(reopened.available, 11345)
        XCTAssertEqual(reopened.planned(.groceries), 51000)
        XCTAssertEqual(defaults.data(forKey: "novemberSampleBudget.v1"), data)
    }

    func testImportPreservesNamedAccountsDepositsAndSavings() throws {
        let suite = "TritonMigration-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let accountID = UUID()
        let purchaseID = UUID()
        let receiptID = UUID()
        let day = Budget.sampleDate.timeIntervalSinceReferenceDate
        let snapshot: [String: Any] = [
            "accounts": [["id": accountID.uuidString, "name": "Joint", "kind": "Checking", "institution": "Local Bank"]],
            "purchases": [["id": purchaseID.uuidString, "merchant": "Market", "pocket": "groceries",
                           "category": "Food", "date": day, "cents": 125, "accountID": accountID.uuidString]],
            "receipts": [["id": receiptID.uuidString, "pocket": "paychecks", "cents": 40000, "date": day]],
            "available": 12000, "monthlyPlans": ["japan", 15000],
            "savings": ["japan", ["openingBalance": 80000, "contributed": 2000]]
        ]
        defaults.set(try JSONSerialization.data(withJSONObject: snapshot), forKey: "novemberSampleBudget.v1")
        let budget = try Budget(container: TritonSchema.container(inMemory: true), legacyDefaults: defaults, referenceDate: Budget.sampleDate)
        let joint = try XCTUnwrap(budget.accounts.first { $0.id == accountID })
        XCTAssertEqual(joint.name, "Joint")
        XCTAssertEqual(joint.transactions.map(\.id), [purchaseID])
        XCTAssertEqual(budget.receipts(for: .paychecks).first?.id, receiptID)
        XCTAssertEqual(budget.receipts(for: .paychecks).first?.accountID, BankAccount.manualID)
        XCTAssertEqual(budget.balance(.japan), 82000)
        XCTAssertEqual(budget.planned(.japan), 15000)
        XCTAssertEqual(budget.available, 12000)
    }

    func testPurchasesAndDepositsRequireAccountRelationships() throws {
        let container = try TritonSchema.container(inMemory: true)
        let budget = try Budget(container: container, legacyDefaults: nil, referenceDate: Budget.sampleDate)
        let account = BankAccount(name: " Household Checking ", institution: "Example Bank", kind: .checking)
        var purchase = try XCTUnwrap(budget.purchases.first)
        let original = purchase
        purchase.accountID = account.id
        let receipt = IncomeReceipt(pocket: .paychecks, cents: 15000, date: Budget.sampleDate, accountID: account.id)
        XCTAssertFalse(budget.editTransaction(purchase))
        XCTAssertFalse(budget.save(receipt))
        XCTAssertTrue(budget.save(account))
        XCTAssertTrue(budget.editTransaction(purchase))
        budget.undoTransaction()
        XCTAssertEqual(budget.purchase(withID: purchase.id), original)
        budget.redoTransaction()
        XCTAssertTrue(budget.save(receipt))
        let fresh = ModelContext(container)
        let accounts = try fresh.fetch(FetchDescriptor<BankAccount>())
        let checking = try XCTUnwrap(accounts.first { $0.id == account.id })
        XCTAssertEqual(checking.name, "Household Checking")
        XCTAssertEqual(Set(checking.transactions.map(\.id)), [purchase.id, receipt.id])
        XCTAssertTrue(checking.transactions.allSatisfy { $0.account === checking })
    }
}
