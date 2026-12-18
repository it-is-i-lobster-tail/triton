import Foundation
import SwiftData
import XCTest
@testable import Triton

@MainActor
final class HouseholdStoreTests: XCTestCase {
    func testTestHostUsesDisposableDevStorage() throws {
        XCTAssertEqual(Bundle.main.bundleIdentifier, "com.brendonstanley.Triton.dev")
        XCTAssertTrue(HouseholdStore.testing)
        let budget = try HouseholdStore.open()
        XCTAssertTrue(try XCTUnwrap(budget.container.configurations.first).isStoredInMemoryOnly)
        XCTAssertThrowsError(try HouseholdStore.reset(budget.container))
    }

    func testPersonalStartsEmptyAndNeverImportsOldSample() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let old = try TritonSchema.container(url: root.appending(path: "Triton.store"))
        let fixture = try Budget(container: old, seed: .fixture(nil), referenceDate: Budget.sampleDate)
        XCTAssertFalse(fixture.purchases.isEmpty)

        do {
            let personal = try HouseholdStore.personal(in: root)
            XCTAssertEqual(Set(personal.envelopes), Set(Pocket.builtIns))
            XCTAssertEqual(personal.accounts.map(\.name), ["Manual account"])
            XCTAssertTrue(personal.transactionEntries.isEmpty)
            XCTAssertTrue(personal.months.allSatisfy { month in
                month.available == 0 && month.envelopes.allSatisfy {
                    $0.planned == 0 && $0.contributed == 0 && $0.openingBalance == 0 && $0.transactions.isEmpty
                }
            })
            personal.month.available = 125
            try personal.container.mainContext.save()
        }
        let reopened = try HouseholdStore.personal(in: root)
        XCTAssertEqual(reopened.month.available, 125)
        XCTAssertTrue(reopened.transactionEntries.isEmpty)
        XCTAssertThrowsError(try HouseholdStore.reset(reopened.container))
        XCTAssertFalse(fixture.purchases.isEmpty)
    }

    func testDevPersistsThenResetsOnlyItsOwnStore() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let personal = try HouseholdStore.personal(in: root)
        personal.month.available = 999
        try personal.container.mainContext.save()
        let originalAmount: Int
        let originalCount: Int
        do {
            let dev = try HouseholdStore.development(in: root)
            originalAmount = dev.month.available
            originalCount = dev.transactionEntries.count
            XCTAssertGreaterThan(originalCount, 0)
            dev.month.available += 1
            dev.accounts[0].name = "Dev edit"
            try dev.container.mainContext.save()
        }
        do {
            let dev = try HouseholdStore.development(in: root)
            XCTAssertEqual(dev.month.available, originalAmount + 1)
            XCTAssertEqual(dev.transactionEntries.count, originalCount)
            XCTAssertTrue(dev.accounts.contains { $0.name == "Dev edit" })
            let reset = try HouseholdStore.reset(dev.container)
            XCTAssertEqual(reset.month.available, originalAmount)
            XCTAssertFalse(reset.accounts.contains { $0.name == "Dev edit" })
        }
        let reopened = try HouseholdStore.development(in: root)
        XCTAssertEqual(reopened.month.available, originalAmount)
        XCTAssertEqual(reopened.transactionEntries.count, originalCount)
        let reopenedPersonal = try HouseholdStore.personal(in: root)
        XCTAssertEqual(reopenedPersonal.month.available, 999)
    }

    private func temporaryDirectory() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        return root
    }
}
