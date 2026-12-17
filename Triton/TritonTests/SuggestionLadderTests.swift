import XCTest
@testable import Triton

final class SuggestionLadderTests: XCTestCase {
    private struct Fixed: SuggestionProvider {
        let layer: SuggestionLayer
        let answer: Suggestion?
        func suggest(_ field: SuggestionField, for draft: TransactionEvidence) -> Suggestion? { answer }
    }

    private func suggestion(_ value: String, _ confidence: SuggestionConfidence, from layer: SuggestionLayer,
                            field: SuggestionField = .envelope) -> Suggestion {
        Suggestion(field: field, value: value, confidence: confidence, source: layer, reason: "test")
    }

    func testCascadeAsksCheapestLayerFirstAndStopsAtAConfidentAnswer() {
        let cascade = SuggestionCascade([
            Fixed(layer: .onDeviceModel, answer: suggestion("dates", .certain, from: .onDeviceModel)),
            Fixed(layer: .rule, answer: suggestion("gas", .likely, from: .rule))
        ])
        XCTAssertEqual(cascade.resolve(.envelope, for: .init())?.value, "gas")
    }

    func testCascadeFallsBackToTheCheapestTentativeAnswer() {
        let cascade = SuggestionCascade([
            Fixed(layer: .rule, answer: nil),
            Fixed(layer: .pattern, answer: suggestion("groceries", .possible, from: .pattern)),
            Fixed(layer: .embedding, answer: suggestion("treats", .possible, from: .embedding))
        ])
        XCTAssertEqual(cascade.resolve(.envelope, for: .init())?.value, "groceries")
    }

    func testCascadeIgnoresAnswersForAnotherField() {
        let cascade = SuggestionCascade([
            Fixed(layer: .rule, answer: suggestion("Coffee", .certain, from: .rule, field: .category))
        ])
        XCTAssertNil(cascade.resolve(.envelope, for: .init()))
    }

    func testLockedFieldsAreNeverSuggested() {
        let cascade = SuggestionCascade([Fixed(layer: .rule, answer: suggestion("gas", .certain, from: .rule))])
        XCTAssertNil(cascade.resolve(.envelope, for: .init(), locked: [.envelope]))
    }

    func testOnlyDeterministicLayersAutofill() {
        let cascade = SuggestionCascade([])
        XCTAssertTrue(cascade.autofills(suggestion("gas", .likely, from: .rule)))
        XCTAssertFalse(cascade.autofills(suggestion("gas", .possible, from: .rule)))
        XCTAssertFalse(cascade.autofills(suggestion("gas", .certain, from: .pattern)))
        XCTAssertFalse(cascade.autofills(suggestion("gas", .certain, from: .embedding)))
        XCTAssertFalse(cascade.autofills(suggestion("gas", .certain, from: .onDeviceModel)))
        XCTAssertTrue(SuggestionCascade([], patternsAutofill: true).autofills(suggestion("gas", .certain, from: .pattern)))
    }

    func testOutcomeKinds() {
        let top = GroundedSuggestion(choice: .init(id: "gas", name: "Gas"), reason: "", layer: .pattern)
        XCTAssertEqual(SuggestionOutcome(field: .envelope, chosen: "gas", top: top).kind, .accepted)
        XCTAssertEqual(SuggestionOutcome(field: .envelope, chosen: "dates", top: top).kind, .corrected)
        XCTAssertEqual(SuggestionOutcome(field: .envelope, chosen: "dates", top: top).suggestedBy, .pattern)
        XCTAssertEqual(SuggestionOutcome(field: .envelope, chosen: "dates", top: nil).kind, .manual)
        XCTAssertNil(SuggestionOutcome(field: .envelope, chosen: "dates", top: nil).suggestedBy)
    }

    @MainActor
    func testSavingAPurchaseLogsOutcomesAndLocksTheirFields() throws {
        let budget = Budget.inMemory()
        let purchase = Purchase(merchant: "Shell", cents: 4_200, category: "Fuel", pocket: .gas,
                                date: budget.defaultEntryDate, accountID: BankAccount.manualID)
        let outcomes = [
            SuggestionOutcome(field: .envelope, chosen: "gas", suggested: "gas", suggestedBy: .onDeviceModel),
            SuggestionOutcome(field: .category, chosen: "fuel", suggested: "car wash", suggestedBy: .embedding),
            SuggestionOutcome(field: .merchant, chosen: "Shell")
        ]
        XCTAssertTrue(budget.save(purchase, outcomes: outcomes))

        XCTAssertEqual(budget.lockedFields(for: purchase.id), [.envelope, .category, .merchant])
        let events = budget.suggestionEvents(for: purchase.id)
        XCTAssertEqual(events.compactMap(\.kind).sorted { $0.rawValue < $1.rawValue }, [.accepted, .corrected, .manual])

        let accuracy = SuggestionAccuracy(budget.suggestionEvents())
        XCTAssertEqual(accuracy[.onDeviceModel].rate, 1)
        XCTAssertEqual(accuracy[.embedding].rate, 0)
        XCTAssertNil(accuracy[.rule].rate)
    }

    @MainActor
    func testAFailedSaveLogsNothing() {
        let budget = Budget.inMemory()
        let invalid = Purchase(merchant: "", cents: 0, category: "", pocket: .gas,
                               date: budget.defaultEntryDate, accountID: BankAccount.manualID)
        XCTAssertFalse(budget.save(invalid, outcomes: [SuggestionOutcome(field: .envelope, chosen: "gas")]))
        XCTAssertTrue(budget.suggestionEvents().isEmpty)
    }
}
