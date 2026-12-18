import SwiftData
import XCTest
@testable import Triton

@MainActor
final class BudgetMaintenanceTests: XCTestCase {
    private func date(_ month: Int, _ day: Int, zone: String = "America/Los_Angeles") -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        return calendar.date(from: DateComponents(year: 2026, month: month, day: day))!
    }

    func testLegacyPeriodsMergeOnceAndPreserveFundingAndTransactionLinks() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "household.store")
        let ids = [UUID(), UUID(), UUID(), UUID()]
        let first = date(11, 1, zone: "Pacific/Kiritimati") // October in UTC
        let second = date(11, 1, zone: "America/Los_Angeles")
        try LegacyStoreFixture.write(url: url, starts: [first, second], ids: ids)
        for _ in 0..<2 {
            let container = try TritonSchema.container(url: url)
            let budget = try Budget(container: container, legacyDefaults: nil, referenceDate: date(11, 20))
            let context = container.mainContext
            XCTAssertEqual(budget.months.count, 4)
            XCTAssertEqual(try context.fetchCount(FetchDescriptor<BudgetMonth>()), 4)
            XCTAssertEqual(budget.available, 300)
            XCTAssertNil(budget.month.reviewedTotals)
            XCTAssertEqual(budget.planned(.japan), 3000)
            XCTAssertEqual(budget.progress(.japan), 600)
            XCTAssertEqual(budget.assigned(.japan), 1300)
            XCTAssertEqual(budget.planned(.paychecks), 2000)
            XCTAssertEqual(budget.planned(.gas), 333)
            XCTAssertEqual(budget.month.envelopes.count, Pocket.builtIns.count)
            XCTAssertEqual(try context.fetchCount(FetchDescriptor<BankTransaction>()), 4)
            XCTAssertEqual(Set(budget.purchases.map(\.id)), Set(ids.prefix(2)))
            XCTAssertEqual(Set(budget.receipts(for: .paychecks).map(\.id)), Set(ids.suffix(2)))
            for (i, accountID) in ids.prefix(2).enumerated() {
                let account = try XCTUnwrap(budget.accounts.first { $0.id == accountID })
                XCTAssertEqual(Set(account.transactions.map(\.id)), [ids[i], ids[2 + i]])
                let purchase = try XCTUnwrap(budget.purchase(withID: ids[i]))
                XCTAssertEqual(purchase.notesText, "note \(i)")
                XCTAssertEqual(purchase.cents, 10 + i)
                XCTAssertEqual(purchase.accountID, accountID)
                XCTAssertEqual(purchase.date, i == 0 ? first : second)
                XCTAssertEqual(purchase.pocket, i == 0 ? .japan : .gas)
            }
        }
    }

    func testMigrationFailureRollsBackAndCanBeRetried() throws {
        let container = try TritonSchema.container(inMemory: true)
        let context = container.mainContext
        let a = BudgetMonth(start: date(11, 10), available: Int.max - 1)
        let b = BudgetMonth(start: date(11, 10), available: 1)
        a.periodKey = date(11, 1, zone: "Asia/Tokyo")
        b.periodKey = date(11, 1)
        context.insert(a)
        context.insert(b)
        context.insert(EnvelopePlan(pocket: .gas, planned: 1, openingBalance: 0, contributed: 0, month: b))
        try context.save()
        XCTAssertThrowsError(try Budget(container: container, legacyDefaults: nil, referenceDate: date(11, 20)))
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<BudgetMonth>()), 2)
        XCTAssertNil(a.envelopeSet)
        XCTAssertEqual(a.available, Int.max - 1)
        XCTAssertEqual(b.planned(.gas), 1)
        XCTAssertEqual(a.envelopes.count, 0)
        a.available = 50
        try context.save()
        let budget = try Budget(container: container, legacyDefaults: nil, referenceDate: date(11, 20))
        XCTAssertEqual(budget.available, 51)
        XCTAssertEqual(budget.planned(.gas), 1)
    }

    func testBackfillUsesTheStoredEnvelopeSetAndPreservesExistingEdits() throws {
        let container = try TritonSchema.container(inMemory: true)
        let context = container.mainContext
        let old = BudgetMonth(start: date(1, 8), available: 123)
        old.envelopeSet = "housing"
        context.insert(old)
        context.insert(EnvelopePlan(pocket: .housing, planned: 321, openingBalance: 0, contributed: 0, month: old))
        try context.save()
        for _ in 0..<2 {
            _ = try Budget(container: container, legacyDefaults: nil, referenceDate: date(11, 20))
            XCTAssertEqual(old.planned(.housing), 321)
            XCTAssertEqual(old.envelopeSet, BudgetMonth.envelopeSet(for: Pocket.builtIns))
            XCTAssertEqual(old.envelopes.count, Pocket.builtIns.count)
            XCTAssertFalse(context.hasChanges)
        }
    }

    func testClockRolloverPreservesSelectionAndUsesTodayForNewEntries() throws {
        var now = date(11, 23)
        let budget = try Budget(container: TritonSchema.container(inMemory: true), legacyDefaults: nil, clock: { now })
        XCTAssertEqual(budget.defaultEntryDate, now)
        let november = budget.month.periodKey
        now = date(12, 4)
        try budget.refreshCalendar()
        XCTAssertEqual(budget.month.periodKey, november)
        XCTAssertEqual(budget.defaultEntryDate, budget.monthStart)
        XCTAssertEqual(budget.months.filter { budget.isPlanning($0.periodKey) }.count, 3)
        budget.selectMonth(now)
        XCTAssertFalse(budget.isPlanning(budget.monthStart))
        XCTAssertEqual(budget.defaultEntryDate, now)
        let calendar = Calendar(identifier: .gregorian)
        XCTAssertEqual(calendar.component(.month, from: try XCTUnwrap(budget.months.last).periodKey), 3)
        now = date(12, 5)
        XCTAssertEqual(budget.defaultEntryDate, now)
        XCTAssertEqual(Budget.inMemory().defaultEntryDate, Budget.sampleDate)
    }

    func testContinuousNotesAndLaterSheetSaveUndoIndependently() throws {
        let budget = Budget.inMemory()
        let original = try XCTUnwrap(budget.purchases.first)
        for text in ["t", "te", "text"] {
            XCTAssertTrue(budget.editNotes(text, for: original.id))
            let reader = ModelContext(budget.container)
            let id = original.id
            let stored = try reader.fetch(FetchDescriptor<BankTransaction>(predicate: #Predicate { $0.id == id })).first
            XCTAssertEqual(stored?.notes, text)
        }
        XCTAssertEqual(budget.purchases.first { $0.id == original.id }?.notes, "text")
        var sheet = original
        sheet.cents += 100
        XCTAssertTrue(budget.save(sheet, preservingNotes: true))
        sheet.notes = "text"
        budget.undoTransaction()
        XCTAssertEqual(budget.purchase(withID: original.id)?.notes, "text")
        XCTAssertEqual(budget.purchase(withID: original.id)?.cents, original.cents)
        budget.undoTransaction()
        XCTAssertEqual(budget.purchases.first { $0.id == original.id }, original)
        XCTAssertFalse(budget.canUndoTransaction)
        budget.redoTransaction()
        budget.redoTransaction()
        XCTAssertEqual(budget.purchases.first { $0.id == original.id }, sheet)

        XCTAssertTrue(budget.editNotes("another", for: sheet.id))
        budget.endNoteEditing()
        XCTAssertTrue(budget.editNotes("new session", for: sheet.id))
        budget.undoTransaction()
        XCTAssertEqual(budget.purchase(withID: sheet.id)?.notes, "another")
    }

    func testSnapshotAndPlanTotalsTrackInsertMoveDateChangeUndoAndMonthSelection() throws {
        let budget = Budget.inMemory(sampleHousehold: true)
        let count = budget.purchases.count
        var purchase = Purchase(merchant: "Bench", cents: 100, category: "Food", pocket: .groceries,
                                date: budget.monthStart, accountID: BankAccount.manualID)
        XCTAssertTrue(budget.save(purchase))
        XCTAssertEqual(budget.purchases.count, count + 1)
        let original = purchase
        purchase.pocket = .dates
        purchase.date = budget.activeMonthInterval.end.addingTimeInterval(-1)
        XCTAssertTrue(budget.editTransaction(purchase))
        XCTAssertEqual(budget.purchases.first, purchase)
        XCTAssertTrue(budget.purchases(for: .dates).contains(purchase))
        XCTAssertFalse(budget.purchases(for: .groceries).contains(original))
        let displayed: [BudgetGroup] = [.essentials, .flexible, .savings]
        let totals = MonthlyPlanTotals(month: budget.month, groups: displayed)
        XCTAssertEqual(totals.allowance, 420_000)
        XCTAssertEqual(totals.total.actual, 437_309)
        for pocket in Pocket.builtIns where displayed.contains(pocket.group) {
            XCTAssertEqual(totals.pockets[pocket]?.actual, budget.progress(pocket))
            XCTAssertEqual(totals.pockets[pocket]?.planned, budget.planned(pocket))
        }
        budget.undoTransaction()
        XCTAssertTrue(budget.purchases(for: .groceries).contains(original))
        let month = budget.month.periodKey
        budget.selectMonth(try XCTUnwrap(budget.months.last).periodKey)
        XCTAssertTrue(budget.purchases.isEmpty)
        var otherMonth = original
        otherMonth.date = budget.monthStart
        XCTAssertFalse(budget.save(otherMonth))
        budget.selectMonth(month)
        XCTAssertTrue(budget.purchases.contains(original))
    }
}
