import SwiftData
import XCTest
@testable import Triton

@MainActor
final class EnvelopeCustomizationTests: XCTestCase {
    private func temporaryStore() throws -> (url: URL, cleanup: () -> Void) {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return (directory.appending(path: "household.store"), { try? FileManager.default.removeItem(at: directory) })
    }

    func testNewStoreStartsWithTheBuiltInEnvelopes() throws {
        let budget = Budget.inMemory()
        XCTAssertEqual(budget.envelopes, Pocket.builtIns)
        XCTAssertEqual(budget.activeEnvelopes, Pocket.builtIns)
        XCTAssertEqual(Pocket.housing.title, "Housing")
        XCTAssertEqual(Pocket.japan.goalTarget, 300_000)
        XCTAssertTrue(Pocket.housing.isBuiltIn)
    }

    func testCreatedEnvelopeGetsARowInEveryMonthAndSurvivesReopening() throws {
        let store = try temporaryStore()
        defer { store.cleanup() }
        let created: Pocket
        do {
            let budget = try Budget(container: TritonSchema.container(url: store.url), legacyDefaults: nil,
                                    referenceDate: Budget.sampleDate)
            created = try XCTUnwrap(budget.createEnvelope(title: "  Kids’ activities ", group: .flexible,
                                                          symbol: "figure.and.child.holdinghands"))
            XCTAssertFalse(created.isBuiltIn)
            XCTAssertEqual(created.title, "Kids’ activities")
            XCTAssertEqual(created.group, .flexible)
            XCTAssertEqual(budget.envelopes.last, created)
            for month in budget.months {
                XCTAssertNotNil(month.envelope(created), month.title)
                XCTAssertEqual(month.planned(created), 0)
                XCTAssertEqual(month.envelopeSet, BudgetMonth.envelopeSet(for: budget.envelopes))
            }
            XCTAssertEqual(budget.planned(.groceries), budget.month.planned(.groceries))
        }
        let reopened = try Budget(container: TritonSchema.container(url: store.url), legacyDefaults: nil,
                                  referenceDate: Budget.sampleDate)
        XCTAssertEqual(reopened.envelopes.count, Pocket.builtIns.count + 1)
        let restored = try XCTUnwrap(reopened.envelope(withID: created.rawValue))
        XCTAssertEqual(restored.title, "Kids’ activities")
        XCTAssertEqual(restored.symbol, "figure.and.child.holdinghands")
        for month in reopened.months {
            XCTAssertEqual(month.envelopes.filter { $0.pocket == restored }.count, 1, month.title)
        }
    }

    func testCustomEnvelopeTakesPlansAndPurchases() throws {
        let store = try temporaryStore()
        defer { store.cleanup() }
        let purchaseID: UUID
        let pocket: Pocket
        do {
            let budget = try Budget(container: TritonSchema.container(url: store.url), legacyDefaults: nil,
                                    referenceDate: Budget.sampleDate)
            pocket = try XCTUnwrap(budget.createEnvelope(title: "Pets", group: .essentials, symbol: "pawprint"))
            let available = budget.available
            let plan = min(5_000, max(0, available))
            if plan > 0 {
                XCTAssertTrue(budget.changePlan(to: plan, for: pocket))
                XCTAssertEqual(budget.planned(pocket), plan)
                XCTAssertEqual(budget.available, available - plan)
            }
            let purchase = Purchase(merchant: "Vet", cents: 1_250, category: "Pets", pocket: pocket,
                                    date: budget.defaultEntryDate, accountID: BankAccount.manualID)
            purchaseID = purchase.id
            XCTAssertTrue(budget.save(purchase))
            XCTAssertEqual(budget.progress(pocket), 1_250)
            XCTAssertEqual(budget.purchases(for: pocket).map(\.id), [purchase.id])
        }
        let reopened = try Budget(container: TritonSchema.container(url: store.url), legacyDefaults: nil,
                                  referenceDate: Budget.sampleDate)
        let saved = try XCTUnwrap(reopened.purchase(withID: purchaseID))
        XCTAssertEqual(saved.pocket, pocket)
        XCTAssertEqual(saved.pocket.title, "Pets")
        XCTAssertEqual(reopened.progress(pocket), 1_250)
    }

    func testNamesMustBeNonEmptyUniqueAndShort() throws {
        let budget = Budget.inMemory()
        XCTAssertNil(budget.createEnvelope(title: "   ", group: .flexible, symbol: "tray"))
        XCTAssertNil(budget.createEnvelope(title: "groceries", group: .flexible, symbol: "tray"))
        XCTAssertNil(budget.createEnvelope(title: String(repeating: "a", count: 41), group: .flexible, symbol: "tray"))
        XCTAssertNil(budget.createEnvelope(title: "Vacation", group: .savings, symbol: "airplane", goalTarget: 0))
        XCTAssertEqual(budget.envelopes.count, Pocket.builtIns.count)
        let vacation = try XCTUnwrap(budget.createEnvelope(title: "Vacation", group: .savings, symbol: "airplane",
                                                           goalTarget: 250_000))
        XCTAssertEqual(vacation.goalTarget, 250_000)
        let gift = try XCTUnwrap(budget.createEnvelope(title: "Gifts", group: .flexible, symbol: "gift", goalTarget: 9))
        XCTAssertNil(gift.goalTarget, "Only savings envelopes keep a goal")
        XCTAssertFalse(budget.updateEnvelope(gift, title: "vacation", symbol: "gift", goalTarget: nil))
        XCTAssertTrue(budget.updateEnvelope(gift, title: "GIFTS", symbol: "gift", goalTarget: nil),
                      "An envelope may change the case of its own name")
    }

    func testRenamingABuiltInEnvelopeShowsOnItsPurchasesAndPersists() throws {
        let store = try temporaryStore()
        defer { store.cleanup() }
        do {
            let budget = try Budget(container: TritonSchema.container(url: store.url), legacyDefaults: nil,
                                    referenceDate: Budget.sampleDate)
            XCTAssertTrue(budget.updateEnvelope(.dates, title: "Family outings", symbol: "figure.2.and.child.holdinghands",
                                                goalTarget: nil))
            XCTAssertEqual(Pocket.dates.title, "Family outings")
            XCTAssertTrue(budget.purchases(for: .dates).allSatisfy { $0.pocket.title == "Family outings" })
            XCTAssertEqual(Pocket.dates.group, .flexible)
        }
        // Another store resets the shared names to its own rows.
        _ = Budget.inMemory()
        XCTAssertEqual(Pocket.dates.title, "Dates")
        _ = try Budget(container: TritonSchema.container(url: store.url), legacyDefaults: nil,
                       referenceDate: Budget.sampleDate)
        XCTAssertEqual(Pocket.dates.title, "Family outings")
        XCTAssertEqual(Pocket.dates.symbol, "figure.2.and.child.holdinghands")
        _ = Budget.inMemory()
    }

    func testArchivedEnvelopesLeaveThePickersButKeepMonthsWithActivity() throws {
        let budget = Budget.inMemory()
        let pets = try XCTUnwrap(budget.createEnvelope(title: "Pets", group: .essentials, symbol: "pawprint"))
        let purchase = Purchase(merchant: "Vet", cents: 900, category: "Pets", pocket: pets,
                                date: budget.defaultEntryDate, accountID: BankAccount.manualID)
        XCTAssertTrue(budget.save(purchase))
        XCTAssertTrue(budget.setArchived(pets, true))
        XCTAssertTrue(pets.isArchived)
        XCTAssertFalse(budget.activeEnvelopes.contains(pets))
        XCTAssertTrue(budget.envelopes.contains(pets))
        XCTAssertTrue(budget.month.visibleEnvelopes(budget.envelopes).contains(pets))
        let later = try XCTUnwrap(budget.months.last)
        XCTAssertFalse(later.visibleEnvelopes(budget.envelopes).contains(pets))
        XCTAssertEqual(budget.progress(pets), 900, "Archiving keeps the money and transactions")
        let funding = PurchaseSuggestionSearch.funding(for: .init(), purchases: [], envelopes: budget.activeEnvelopes,
                                                       excluding: nil)
        XCTAssertFalse(funding.choices.map(\.id).contains(pets.rawValue))
        XCTAssertTrue(budget.setArchived(pets, false))
        XCTAssertTrue(budget.activeEnvelopes.contains(pets))
    }

    func testTheLastIncomeSourceCannotBeArchived() throws {
        let budget = Budget.inMemory()
        XCTAssertTrue(budget.setArchived(.otherIncome, true))
        XCTAssertFalse(budget.setArchived(.paychecks, true))
        XCTAssertFalse(Pocket.paychecks.isArchived)
        XCTAssertTrue(budget.setArchived(.otherIncome, false))
    }

    func testLegacyStoreGainsEnvelopeDefinitionsWithoutChangingItsRows() throws {
        let store = try temporaryStore()
        defer { store.cleanup() }
        let ids = [UUID(), UUID(), UUID(), UUID()]
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let start = calendar.date(from: DateComponents(year: 2026, month: 11, day: 1))!
        try LegacyStoreFixture.write(url: store.url, starts: [start], ids: ids)
        let container = try TritonSchema.container(url: store.url)
        let budget = try Budget(container: container, legacyDefaults: nil, referenceDate: Budget.sampleDate)
        XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<EnvelopeDefinition>()), Pocket.builtIns.count)
        XCTAssertEqual(budget.envelopes, Pocket.builtIns)
        let rows = try container.mainContext.fetch(FetchDescriptor<EnvelopePlan>())
        XCTAssertTrue(rows.allSatisfy { $0.envelopeID == nil && $0.storedKey != .custom })
        XCTAssertEqual(budget.planned(.japan), 1000)
    }
}
