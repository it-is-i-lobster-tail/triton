import XCTest
@testable import Triton

final class CategorySuggestionTests: XCTestCase {
    private let coffee = SuggestionChoice(id: "coffee", name: "Coffee", description: "Brewed drinks.")
    private let rent = SuggestionChoice(id: "rent", name: "Rent", description: "Payments to a landlord.")
    private let vet = SuggestionChoice(id: "pet-dental", name: "Pet Dental Care", description: "A veterinary dental exam.")

    private func previous(_ label: String, merchant: String = "Corner Shop", notes: String = "") -> PastAssignment {
        PastAssignment(transactionID: UUID(), choiceID: label, evidence: TransactionEvidence(merchant: merchant, notes: notes))
    }

    private func request(_ draft: TransactionEvidence, query: String = "", history: [PastAssignment] = [],
                         excluding: UUID? = nil) -> SuggestionRequest {
        SuggestionRequest(search: SuggestionSearch(field: "test category", choices: [coffee, rent, vet],
                                                    draft: draft, history: history, excluding: excluding), query: query)
    }

    // Known unit vectors isolate retrieval arithmetic from the version of macOS's embedding model.
    private func retrieve(_ request: SuggestionRequest) throws -> RetrievedSuggestions {
        let vectors: [String: [Float]] = [coffee.document: [1, 0, 0], rent.document: [0, 1, 0], vet.document: [0, 0, 1],
                                           "cleaned my cat's teeth": [0, 0, 1], "latte": [1, 0, 0], "rent": [0, 1, 0]]
        return try XCTUnwrap(SuggestionRetrieval.retrieve(request) { vectors[$0] })
    }

    func testCosineFindsParaphraseAndTypedSearchRemovesUnrelatedHistory() throws {
        let draft = TransactionEvidence(notes: "cleaned my cat's teeth")
        let found = try retrieve(request(draft))
        XCTAssertEqual(found.choices.first?.id, vet.id)
        let history = [previous("coffee", merchant: "STARBUCKS #321"), previous("coffee", merchant: "Starbucks")]
        let opaque = TransactionEvidence(merchant: "Starbucks #14")
        XCTAssertEqual(try retrieve(request(opaque, history: history)).choices.first?.id, coffee.id)
        let typed = try retrieve(request(opaque, query: "rent", history: history))
        XCTAssertEqual(typed.choices.map(\.id), [rent.id])
        let packet = SuggestionGrounding(typed)
        XCTAssertTrue(packet.accepted([CitedChoice(choice: "C1", evidence: ["Q"], quote: "")]).isEmpty)
    }

    func testTransferEnvelopeSearchUsesLocalRankingWithoutPurchaseEvidence() throws {
        let emergency = PurchaseSuggestionSearch.envelopeChoice(.emergency)
        let japan = PurchaseSuggestionSearch.envelopeChoice(.japan)
        let search = SuggestionSearch(field: SuggestionSearch.transferEnvelopeField,
                                     choices: [japan, emergency], draft: .init(), history: [])
        let request = SuggestionRequest(search: search, query: "rainy day")
        let vectors: [String: [Float]] = ["rainy day": [1, 0], emergency.document: [1, 0], japan.document: [0, 1]]
        let found = try XCTUnwrap(SuggestionRetrieval.retrieve(request) { vectors[$0] })
        XCTAssertEqual(search.rankedMatches(request.query, semantic: found.choices), [emergency])
        XCTAssertEqual(search.rankedMatches("emerg", semantic: [japan, emergency]), [emergency, japan])
        XCTAssertFalse(SuggestionRequest(search: search, query: "").hasRetrievalEvidence)
    }

    func testConflictCountsCoverFullLedgerAndExamplesContainCompetingAssignments() throws {
        var history = (0..<9).map { _ in previous("coffee") }
        history += (0..<3).map { _ in previous("rent") }
        let packet = SuggestionGrounding(try retrieve(request(TransactionEvidence(merchant: "Corner Shop"), history: history)))
        let candidate = try XCTUnwrap(packet.input.candidates.first { $0.name == "Coffee" })
        XCTAssertEqual(candidate.sameMerchant, VoteCount(matches: 9, total: 12))
        XCTAssertEqual(packet.input.examples.count, 6)
        XCTAssertEqual(Set(packet.input.examples.map(\.assignedLabel)), ["Coffee", "Rent"])
        let selection = CitedChoice(choice: candidate.id, evidence: ["HM"], quote: "")
        XCTAssertTrue(try XCTUnwrap(packet.accepted([selection]).first).reason.contains("9 of 12"))
        let minority = try XCTUnwrap(packet.input.candidates.first { $0.name == "Rent" })
        XCTAssertTrue(packet.accepted([CitedChoice(choice: minority.id, evidence: ["HM"], quote: "")]).isEmpty)
    }

    func testOneExampleRequiresCorroborationAndSelfCannotVote() throws {
        let old = previous("coffee")
        let draft = TransactionEvidence(merchant: "Corner Shop")
        let packet = SuggestionGrounding(try retrieve(request(draft, history: [old])))
        XCTAssertTrue(packet.accepted([CitedChoice(choice: "C1", evidence: ["H1"], quote: "")]).isEmpty)
        let typed = SuggestionGrounding(try retrieve(request(draft, query: "cof", history: [old])))
        XCTAssertEqual(typed.accepted([CitedChoice(choice: "C1", evidence: ["H1", "Q"], quote: "")]).first?.id, "coffee")
        XCTAssertEqual(typed.accepted([CitedChoice(choice: "C1", evidence: ["H1"], quote: "")]).first?.id, "coffee")
        let prefix = try XCTUnwrap(typed.input.candidates.first?.supportedPrefix)
        XCTAssertEqual(typed.accepted([CitedChoice(choice: "C1", evidence: [prefix], quote: "")]).first?.id, "coffee")
        let editing = request(draft, query: "cof", history: [old], excluding: old.transactionID)
        XCTAssertTrue(try retrieve(editing).history.examples.isEmpty)
    }

    func testOnlyVerifiableReferencesAndVerbatimQuotesSurvive() throws {
        let packet = SuggestionGrounding(try retrieve(request(TransactionEvidence(notes: "cleaned my cat's teeth"))))
        let valid = CitedChoice(choice: "C1", evidence: ["N"], quote: "my cat's teeth")
        let bad = [CitedChoice(choice: "C999", evidence: ["N"], quote: valid.quote),
                   CitedChoice(choice: "C1", evidence: ["H99"], quote: ""),
                   CitedChoice(choice: "C1", evidence: ["N"], quote: "paid the vet $140"),
                   CitedChoice(choice: "C1", evidence: ["HM"], quote: "")]
        XCTAssertTrue(packet.accepted(bad).isEmpty)
        let accepted = packet.accepted(bad + [valid, valid])
        XCTAssertEqual(accepted.map(\.id), [vet.id])
        XCTAssertTrue(try XCTUnwrap(accepted.first).reason.contains("my cat's teeth"))
    }

    func testHistoryFromSimilarNotesRequiresActualAgreeingExamples() throws {
        let notes = "cleaned my cat's teeth"
        let history = [previous(vet.id, merchant: "Clinic A", notes: notes),
                       previous(vet.id, merchant: "Clinic B", notes: notes)]
        let packet = SuggestionGrounding(try retrieve(request(.init(notes: notes), history: history)))
        let candidate = try XCTUnwrap(packet.input.candidates.first { $0.name == vet.name })
        XCTAssertEqual(candidate.nearestNotes, VoteCount(matches: 2, total: 2))
        XCTAssertTrue(packet.accepted([CitedChoice(choice: candidate.id, evidence: ["HN"], quote: "")]).isEmpty)
        let grounded = CitedChoice(choice: candidate.id, evidence: ["HN", "H1", "H2"], quote: "")
        XCTAssertTrue(try XCTUnwrap(packet.accepted([grounded]).first).reason.contains("2 of the 2"))
    }

    func testLongEditedNoteKeepsItsEndingAndCannotCiteTheTruncationMarker() throws {
        let note = "First visit " + String(repeating: "🐈", count: 150) + " correction: pet dental cleaning"
        let req = request(.init(notes: note))
        let retrieved = try XCTUnwrap(SuggestionRetrieval.retrieve(req) { _ in [1, 0] })
        let packet = SuggestionGrounding(retrieved, compact: true)
        XCTAssertTrue(packet.input.purchase.notes.hasPrefix("First visit"))
        XCTAssertTrue(packet.input.purchase.notes.hasSuffix("pet dental cleaning"))
        XCTAssertLessThanOrEqual(packet.input.purchase.notes.utf8.count, 160)
        XCTAssertFalse(packet.input.purchase.notes.contains("\u{FFFD}"))
        let key = try XCTUnwrap(packet.input.candidates.first { $0.name == vet.name }).id
        let seam = SuggestionText.omission + "🐈"
        XCTAssertTrue(packet.accepted([CitedChoice(choice: key, evidence: ["N"], quote: seam)]).isEmpty)
        XCTAssertEqual(packet.accepted([CitedChoice(choice: key, evidence: ["N"], quote: "pet dental cleaning")]).first?.id, vet.id)
    }

    func testExactNamePinnedInTwelveAndGeneratedOrderWins() throws {
        let choices = (0..<17).map { SuggestionChoice(id: String($0), name: $0 == 16 ? "Plan" : "Plan \($0)") }
        let search = SuggestionSearch(field: "envelope", choices: choices, draft: .init(notes: "project"), history: [])
        let req = SuggestionRequest(search: search, query: "plan")
        let shortlist = try XCTUnwrap(SuggestionRetrieval.retrieve(req) { _ in [1, 0] })
        XCTAssertEqual(shortlist.choices.count, 12)
        XCTAssertEqual(shortlist.choices.first?.id, "16")
        let packet = SuggestionGrounding(shortlist)
        let reverse = Array(packet.input.candidates.prefix(8).reversed())
        let ordered = packet.accepted(reverse.map { CitedChoice(choice: $0.id, evidence: ["Q", "N"], quote: "project") })
        XCTAssertEqual(ordered.map(\.choice.name), reverse.map(\.name))
        let all = search.results(matching: "", currentID: "missing", generated: ordered)
        let capped = search.results(matching: "", currentID: try XCTUnwrap(ordered.first).id, generated: ordered)
        XCTAssertEqual(all.suggested.count, 8)
        XCTAssertEqual(capped.suggested.count, 4)
        for sections in [all, capped] {
            let ids = sections.suggested.map(\.id) + sections.names.map(\.id)
            XCTAssertEqual(ids.count, choices.count)
            XCTAssertEqual(Set(ids), Set(choices.map(\.id)))
        }
    }

    func testNamesAreImmediateAndIndependentOfModels() {
        let choices = [SuggestionChoice(id: "1", name: "House Rent"), SuggestionChoice(id: "2", name: "Rental Deposit"),
                       rent, SuggestionChoice(id: "3", name: "Housing", description: "Rent and services.")]
        let search = SuggestionSearch(field: "category", choices: choices, draft: TransactionEvidence(), history: [])
        XCTAssertEqual(search.results(matching: "", currentID: "", generated: []).names.map(\.id), choices.map(\.id))
        XCTAssertEqual(search.results(matching: " RéNt ", currentID: "", generated: []).names.map(\.id), ["rent", "2", "1"])
    }

    func testUnavailableGenerationOrEmbeddingsSilentlyYieldsNameSearch() async {
        for available in [false, true] {
            let pipeline = SuggestionPipeline(isAvailable: { available }, retrieve: { _ in
                if !available { XCTFail("An unavailable generator must not start retrieval.") }
                return nil
            }, generate: { _ in XCTFail("Missing embeddings must not start generation."); return [] })
            let req = request(.init(merchant: "Target"), query: "rent")
            let picks = await pipeline.suggestions(for: req)
            let results = req.search.results(matching: req.query, currentID: "", generated: picks)
            XCTAssertTrue(results.suggested.isEmpty)
            XCTAssertEqual(results.names.map(\.id), ["rent"])
        }
    }

    @MainActor
    func testCategoryHistoryAcrossMonthsExcludesSelfAndRefreshesAfterChanges() async throws {
        let budget = Budget.inMemory(sampleHousehold: true)
        let original = try XCTUnwrap(budget.purchases.first { $0.merchant == "Morning Press" })
        func request() -> SuggestionRequest {
            let search = SymbolCatalog.categorySearch(for: .init(merchant: original.merchant),
                purchases: budget.categoryHistory(through: original.date), current: original.category, excluding: original.id)
            return SuggestionRequest(search: search, query: "")
        }
        let before = request()
        XCTAssertFalse(before.search.history.contains { $0.transactionID == original.id })
        XCTAssertTrue(before.search.history.allSatisfy { ($0.evidence.date ?? .distantFuture) <= original.date })
        let picks = try await CategorySuggestionEngine.shared.suggestions(for: before)
        XCTAssertEqual(picks.map(\.id), ["coffee", "food"])
        XCTAssertTrue(try XCTUnwrap(picks.first).reason.contains("3 of 3"))
        var competing = original
        competing.id = UUID()
        XCTAssertTrue(budget.save(competing))
        competing.category = "Books"
        XCTAssertTrue(budget.editTransaction(competing))
        let changed = try await CategorySuggestionEngine.shared.suggestions(for: request())
        XCTAssertTrue(changed.isEmpty)
        budget.undoTransaction()
        let restored = try await CategorySuggestionEngine.shared.suggestions(for: request())
        XCTAssertEqual(restored.map(\.id), ["coffee", "food"])
    }

    func testRankedAlternativesRespectEvidenceQueryAndEligibleCategories() throws {
        let choices = SymbolCatalog.publicChoices
        let garage = try XCTUnwrap(choices.first { $0.id == "parking garage" })
        let pick = GroundedSuggestion(choice: garage, reason: "An indoor parking receipt.")
        func ids(_ query: String, choices eligible: [SuggestionChoice] = []) -> [String] {
            CategoryAlternatives.ranked(pick, choices: eligible.isEmpty ? choices : eligible, query: query).map(\.id)
        }
        XCTAssertEqual(ids(""), ["parking garage", "parking", "transportation"])
        XCTAssertEqual(ids("par"), ["parking garage", "parking"])
        XCTAssertEqual(ids("trans"), ["transportation"])
        XCTAssertTrue(ids("train").isEmpty)
        XCTAssertEqual(ids("", choices: [garage]), ["parking garage"])
        let venue = try XCTUnwrap(choices.first { $0.id == "airport parking" })
        let variants = try XCTUnwrap(CategoryAlternatives.comparableVariants(of: venue.id, in: choices, note: "parked near the exit"))
        XCTAssertEqual(variants.supported(venue, by: "parked near the exit").id, "parking")
        XCTAssertEqual(variants.supported(venue, by: "overnight at the airport").id, venue.id)
        XCTAssertNil(CategoryAlternatives.comparableVariants(of: venue.id, in: choices, note: "overnight at the airport"))
        XCTAssertTrue(CategoryAlternatives.ranked(nil, choices: choices, query: "").isEmpty)
        var tentative = pick
        tentative.supportsAlternatives = false
        XCTAssertEqual(CategoryAlternatives.ranked(tentative, choices: choices, query: ""), [tentative])
        let custom = GroundedSuggestion(choice: .init(id: "my events", name: "My Events"), reason: "Previously used.")
        XCTAssertEqual(CategoryAlternatives.ranked(custom, choices: choices + [custom.choice], query: ""), [custom])
        for choice in choices {
            let primary = GroundedSuggestion(choice: choice, reason: "Catalog check")
            let output = CategoryAlternatives.ranked(primary, choices: choices, query: "")
            XCTAssertEqual(output.first, primary)
            XCTAssertLessThanOrEqual(output.count, 4)
            XCTAssertEqual(Set(output.map(\.id)).count, output.count)
        }
    }

    @MainActor
    func testLocalCorrectionsUndoAndCustomLabelsUseTheCurrentBudget() throws {
        let budget = Budget.inMemory()
        var first = Purchase(merchant: "Zelmora", cents: 1800, category: "Art club", pocket: .treats, date: Budget.sampleDate, accountID: BankAccount.manualID)
        var second = first
        second.id = UUID()
        XCTAssertTrue(budget.save(first))
        XCTAssertTrue(budget.save(second))
        func historicalPicks() throws -> [GroundedSuggestion] {
            let search = SymbolCatalog.categorySearch(for: .init(merchant: "Zelmora"), purchases: budget.purchases,
                                                      current: "Other", excluding: nil)
            let packet = SuggestionGrounding(try retrieve(SuggestionRequest(search: search, query: "")))
            guard let candidate = packet.input.candidates.first(where: { $0.name == "Art club" }) else { return [] }
            return packet.accepted([CitedChoice(choice: candidate.id, evidence: ["HM"], quote: "")])
        }
        XCTAssertEqual(try historicalPicks().first?.id, "art club")
        first.category = "Books"
        XCTAssertTrue(budget.editTransaction(first))
        XCTAssertTrue(try historicalPicks().isEmpty)
        budget.undoTransaction()
        XCTAssertEqual(try historicalPicks().first?.id, "art club")
    }

    func testFundingSourceCanUseItsOwnIDsAndIndependentEvidence() throws {
        let funding = [SuggestionChoice(id: "pocket-a", name: "Wallet"), SuggestionChoice(id: "pocket-b", name: "Card")]
        let history = [previous("pocket-a"), previous("pocket-a"), previous("closed-pocket")]
        let search = SuggestionSearch(field: "funding source", choices: funding,
                                      draft: .init(merchant: "Corner Shop", relatedChoiceID: "coffee"), history: history)
        let packet = SuggestionGrounding(try retrieve(SuggestionRequest(search: search, query: "")))
        XCTAssertEqual(packet.input.field, "funding source")
        XCTAssertEqual(packet.input.candidates.first?.sameMerchant, VoteCount(matches: 2, total: 2))
        XCTAssertEqual(packet.accepted([CitedChoice(choice: "C1", evidence: ["HM"], quote: "")]).first?.id, "pocket-a")
    }

    @MainActor
    func testPurchasePickersUseFieldSpecificHistoryAndExcludeTheCurrentPurchase() throws {
        let budget = Budget.inMemory()
        let draft = TransactionEvidence(merchant: "Corner Market")
        let current = try XCTUnwrap(budget.purchases.first { $0.merchant == draft.merchant })
        let funding = PurchaseSuggestionSearch.funding(for: draft, purchases: budget.purchases, excluding: nil)
        let account = PurchaseSuggestionSearch.account(for: draft, purchases: budget.purchases,
                                                       accounts: budget.accounts, excluding: nil)
        let nonSpendingPockets: Set<Pocket> = [.emergency, .japan, .paychecks, .otherIncome]
        let eligiblePockets = Set(Pocket.builtIns).subtracting(nonSpendingPockets)
        XCTAssertEqual(Set(funding.choices.map(\.id)), Set(eligiblePockets.map(\.rawValue)))
        XCTAssertEqual(Set(account.choices.map(\.id)), Set(budget.accounts.map { $0.id.uuidString }))
        XCTAssertEqual(SuggestionPipeline.merchantSuggestions(for: .init(search: funding, query: "")).first?.id,
                       Pocket.groceries.rawValue)
        XCTAssertEqual(SuggestionPipeline.merchantSuggestions(for: .init(search: account, query: "")).first?.id,
                       current.accountID.uuidString)

        let editing = PurchaseSuggestionSearch.account(for: draft, purchases: budget.purchases,
                                                       accounts: budget.accounts, excluding: current.id)
        XCTAssertFalse(editing.history.contains { $0.transactionID == current.id })
        XCTAssertTrue(SuggestionPipeline.merchantSuggestions(for: .init(search: editing, query: "")).isEmpty)
        XCTAssertTrue(SuggestionPipeline.merchantSuggestions(for: .init(search: account, query: "saving")).isEmpty)
    }

    func testAccountSuggestionRequiresAnExplicitAccountNameOrRelevantHistory() throws {
        let card = SuggestionChoice(id: "card", name: "Travel Card")
        let search = SuggestionSearch(field: SuggestionSearch.paymentAccountField, choices: [card],
                                      draft: .init(notes: "Airport coffee charged to Travel Card"), history: [])
        let retrieval = try XCTUnwrap(SuggestionRetrieval.retrieve(.init(search: search, query: "")) { _ in [1, 0] })
        let grounding = SuggestionGrounding(retrieval)
        XCTAssertTrue(grounding.accepted([CitedChoice(choice: "C1", evidence: ["N"], quote: "Airport coffee")]).isEmpty)
        XCTAssertEqual(grounding.accepted([CitedChoice(choice: "C1", evidence: ["N"], quote: "Travel Card")]).first?.id,
                       card.id)
    }
}
