import XCTest
@testable import Triton

final class PurchaseEntryTests: XCTestCase {
    @MainActor
    func testNewDraftRequiresEachSelectionAndPostsFreeTextMerchant() throws {
        let budget = Budget.inMemory()
        let account = try XCTUnwrap(budget.accounts.first { $0.id == BankAccount.manualID })
        var draft = PurchaseDraft(original: nil, defaultDate: budget.defaultEntryDate)
        XCTAssertEqual(draft.merchant, "")
        XCTAssertNil(draft.pocket)
        XCTAssertNil(draft.accountID)
        XCTAssertNil(draft.category)

        draft.merchant = " Sunday bakery "
        draft.amount = "8.25"
        XCTAssertNil(draft.purchase(notes: ""))
        draft.pocket = .dates
        XCTAssertNil(draft.purchase(notes: ""))
        draft.accountID = account.id
        XCTAssertNil(draft.purchase(notes: ""))
        draft.category = "Bakery"

        let purchase = try XCTUnwrap(draft.purchase(notes: "Pastries"))
        let previousBalance = budget.balance(.dates)
        XCTAssertTrue(budget.save(purchase))
        XCTAssertEqual(budget.balance(.dates), previousBalance - 825)
        let saved = try XCTUnwrap(budget.purchase(withID: purchase.id))
        XCTAssertEqual(saved.merchant, "Sunday bakery")
        XCTAssertEqual(saved.accountID, account.id)
        let edit = PurchaseDraft(original: saved, defaultDate: .distantFuture)
        XCTAssertEqual(edit.purchase(notes: saved.notesText), saved)
    }

    @MainActor
    func testMerchantHistoryFindsTargetInAnEmptyMonth() throws {
        let budget = Budget.inMemory(sampleHousehold: true)
        let nextMonth = try XCTUnwrap(Calendar.current.date(byAdding: .month, value: 1, to: budget.monthStart))
        budget.selectMonth(nextMonth)
        XCTAssertTrue(budget.purchases.isEmpty)

        let search = PurchaseSuggestionSearch.merchantHistory(purchases: budget.recentPurchasesForMerchantSuggestions())
        let completions = search.merchantCompletions(matching: "T", generated: []).map(\.name)
        XCTAssertTrue(completions.contains("Target"))
        XCTAssertTrue(completions.contains("Trader Joe’s"))
        XCTAssertEqual(completions.filter { $0 == "Target" }.count, 1)
        XCTAssertTrue(search.merchantCompletions(matching: "", generated: []).isEmpty)
    }

    func testExactAndPrefixMatchesStayAheadOfLateContextualSuggestions() {
        let search = PurchaseSuggestionSearch.merchantHistory(purchases: [
            row("Juniper Taproom"), row("Target Express"), row("Target"), row("City Books"), row("TARGET")
        ])
        let books = GroundedSuggestion(choice: .init(id: "city books", name: "Untrusted text"), reason: "Past purchase")
        let taproom = GroundedSuggestion(choice: .init(id: "juniper taproom", name: "Juniper Taproom"), reason: "Past purchase")
        let unknown = GroundedSuggestion(choice: .init(id: "fictional", name: "Fictional"), reason: "No purchase")
        XCTAssertEqual(search.merchantCompletions(matching: "T", generated: []).map(\.name),
                       ["Target Express", "Target", "Juniper Taproom", "City Books"])
        XCTAssertEqual(search.merchantCompletions(matching: " tÁrget ", generated: [books, unknown, books]).map(\.name),
                       ["Target", "Target Express", "City Books"])
        XCTAssertEqual(search.merchantCompletions(matching: "Tap", generated: [books, taproom]).map(\.name),
                       ["Juniper Taproom", "City Books"])
    }

    func testMerchantPipelineUsesComparablePurchasesAndVerifiesCitations() async {
        var search = PurchaseSuggestionSearch.merchantHistory(purchases: [
            row("Field Supply", category: "Sports gear", notes: "Field hockey stick", pocket: .dates),
            row("Gear Co", category: "Sports gear"),
            row("City Books", category: "Books", notes: "Cookbook")
        ])
        search.draft = TransactionEvidence(notes: "Replacement hockey stick", relatedChoiceID: Pocket.dates.rawValue)
        let request = SuggestionRequest(search: search, query: "hockey gear")
        let pipeline = SuggestionPipeline(isAvailable: { true }, retrieve: { request in
            let related: Set<String> = ["hockey gear", "Replacement hockey stick", "Field hockey stick", "Sports gear"]
            return try SuggestionRetrieval.retrieve(request) { related.contains($0) ? [1, 0] : [0, 1] }
        }, generate: { retrieval in
            let packet = SuggestionGrounding(retrieval)
            XCTAssertEqual(packet.input.candidates.map(\.name), ["Field Supply", "Gear Co"])
            let candidate = try XCTUnwrap(packet.input.candidates.first)
            let example = try XCTUnwrap(packet.input.examples.first)
            let other = try XCTUnwrap(packet.input.examples.last)
            XCTAssertEqual(example.purchase.notes, "Field hockey stick")
            XCTAssertEqual(example.purchase.category, "Sports gear")
            XCTAssertTrue(packet.accepted([CitedChoice(choice: candidate.id, evidence: ["Q"], quote: ""),
                                           CitedChoice(choice: candidate.id, evidence: [other.id], quote: "")]).isEmpty)
            return packet.accepted([CitedChoice(choice: candidate.id, evidence: [example.id], quote: "")])
        })
        let picks = await pipeline.suggestions(for: request)
        XCTAssertEqual(search.merchantCompletions(matching: request.query, generated: picks).map(\.name), ["Field Supply"])
    }

    func testMerchantNameSearchWorksWhenTheModelIsUnavailable() async {
        let search = PurchaseSuggestionSearch.merchantHistory(purchases: [row("Target")])
        let pipeline = SuggestionPipeline(isAvailable: { false }, retrieve: { _ in
            XCTFail("Name search must not require retrieval.")
            return nil
        }, generate: { _ in
            XCTFail("Name search must not require generation.")
            return []
        })
        let request = SuggestionRequest(search: search, query: "Tar")
        let picks = await pipeline.suggestions(for: request)
        XCTAssertTrue(picks.isEmpty)
        XCTAssertEqual(search.merchantCompletions(matching: request.query, generated: picks).map(\.name), ["Target"])
    }

    private func row(_ merchant: String, category: String = "Other", notes: String? = nil, pocket: Pocket = .treats) -> Purchase {
        Purchase(merchant: merchant, cents: 1250, category: category, pocket: pocket,
                 date: Date(timeIntervalSince1970: 1_000_000), notes: notes, accountID: BankAccount.manualID)
    }
}
