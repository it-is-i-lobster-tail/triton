import NaturalLanguage
import XCTest
@testable import Triton

final class OnDeviceSuggestionEvaluationTests: XCTestCase {
    private struct Fixture {
        let name: String
        let request: SuggestionRequest
        let acceptable: Set<String>
        let exclude: Set<String>
    }

    private func fixtures() -> [Fixture] {
        func row(_ merchant: String, _ category: String, _ notes: String? = nil) -> Purchase {
            Purchase(merchant: merchant, cents: 1250, category: category, pocket: .treats,
                     date: Date(timeIntervalSince1970: 1_000_000), notes: notes, accountID: BankAccount.manualID)
        }
        func fixture(_ name: String, _ draft: TransactionEvidence, _ expected: Set<String>,
                     history: [Purchase] = [], query: String = "", exclude: Set<String> = []) -> Fixture {
            let search = SymbolCatalog.categorySearch(for: draft, purchases: history, current: "Other", excluding: nil)
            return Fixture(name: name, request: SuggestionRequest(search: search, query: query),
                           acceptable: expected, exclude: exclude)
        }
        let target = [row("Target", "School Supplies", "pens and folders"), row("Target", "School Supplies", "notebooks"),
                      row("Target", "Prescriptions", "medication refill"), row("Target", "Prescriptions", "insulin prescription")]
        var coffee = [row("Starbucks", "Coffee"), row("STARBUCKS #12", "Coffee"), row("Starbucks", "Coffee")]
        for index in coffee.indices { coffee[index].date.addTimeInterval(Double(index) * 32 * 86_400) }
        return [
            fixture("Paraphrase about a pet", .init(notes: "Paid to get my cat’s teeth cleaned"),
                    ["pet dental care"], exclude: ["cat food", "dental care", "dentist"]),
            fixture("Different purchases at one retailer", .init(merchant: "Target", notes: "picked up my insulin refill"),
                    ["prescriptions", "pharmacy"], history: target, exclude: ["school supplies"]),
            fixture("Name in incomplete purchase notes", .init(notes: "school supplies for September"), ["school supplies"]),
            fixture("Edited Notes change the purpose", .init(merchant: "Target", notes: "notebooks and pens for school"),
                    ["school supplies", "classroom supplies"], history: target, exclude: ["prescriptions"]),
            fixture("Consistent prior assignments", .init(merchant: "Starbucks"), ["coffee"], history: coffee),
            fixture("Typing cof with one previous assignment", .init(merchant: "Starbucks"), ["coffee"],
                    history: [coffee[0]], query: "cof", exclude: ["coffee beans", "iced coffee"]),
            fixture("Unrelated typed intent", .init(merchant: "Starbucks"), [], history: coffee, query: "rent"),
            fixture("Ambiguous merchant with conflicting assignments", .init(merchant: "Target"), [], history: target),
            fixture("Only secondary fields supplied", .init(relatedChoiceID: "treats", cents: 1250), []),
            fixture("Explicit purpose beats habitual order", .init(merchant: "Starbucks", notes: "Bought whole beans to brew at home"),
                    ["coffee beans"], history: coffee, exclude: ["coffee"]),
            fixture("Only an estimate", .init(notes: "Waiting for an estimate on an oil change"), []),
            fixture("Uncertain", .init(notes: "Coffee beans?"), []),
            fixture("Name search alone", .init(), [], query: "coffee"),
            fixture("Custom category learned from prior notes", .init(notes: "winter rehearsal"),
                    ["studio dues"], history: [row("First Hall", "Studio dues", "winter rehearsal"),
                                                row("Second Hall", "Studio dues", "winter rehearsal")])
        ]
    }

    func testLexicalCategoryRetrievalRecall() throws {
        let index = CategoryIntentIndex(choices: SymbolCatalog.publicChoices)
        for fixture in fixtures() where !fixture.acceptable.isEmpty {
            let shortlist = try index.decide(fixture.request).candidates
            XCTAssertLessThanOrEqual(shortlist.count, 12)
            XCTAssertFalse(fixture.acceptable.isDisjoint(with: shortlist),
                           "\(fixture.name) missed in retrieval. Shortlist: \(shortlist)")
        }
    }

    func testDisplayedCategorySuggestions() async throws {
        for fixture in fixtures() {
            let picks = try await CategorySuggestionEngine.shared.suggestions(for: fixture.request)
            let sections = fixture.request.search.results(matching: fixture.request.query, currentID: "other", generated: picks)
            let ids = sections.suggested.map(\.id)
            if fixture.acceptable.isEmpty {
                XCTAssertTrue(ids.isEmpty, "\(fixture.name) should abstain, displayed \(ids)")
            } else {
                XCTAssertTrue(fixture.acceptable.contains(ids.first ?? ""), "\(fixture.name) ranked \(ids)")
            }
            XCTAssertTrue(fixture.exclude.isDisjoint(with: ids), "\(fixture.name) displayed \(ids)")
            XCTAssertTrue(picks.allSatisfy { !$0.reason.isEmpty })
        }
    }

    func testParaphraseQualityWithInstalledModel() async throws {
        try XCTSkipUnless(OnDeviceGenerator.available, "Requires available on-device Apple Intelligence.")
        let rows = CategoryNoteQuality.cases
        var exact = 0
        var misses: [String] = []
        var falseSuggestions: [String] = []
        for (note, expected) in rows {
            let search = SymbolCatalog.categorySearch(for: .init(notes: note), purchases: [], current: "Other", excluding: nil)
            let picks = try await CategorySuggestionEngine.shared.suggestions(for: .init(search: search, query: ""))
            let visible = search.results(matching: "", currentID: "other", generated: picks).suggested
            if expected.isEmpty {
                if !visible.isEmpty { falseSuggestions.append(note) }
            } else if visible.first?.id == expected {
                exact += 1
            } else {
                misses.append("\(expected) → \(visible.first?.id ?? "abstained")")
            }
        }
        XCTAssertEqual(rows.filter { !$0.expected.isEmpty }.count, 24)
        XCTAssertEqual(rows.count, 36)
        XCTAssertGreaterThanOrEqual(exact, 20, "Misses: \(misses)")
        XCTAssertLessThanOrEqual(falseSuggestions.count, 1, "Should abstain: \(falseSuggestions)")
    }

    func testResolverAbstentionIsDifferentFromAnUnavailableModel() async throws {
        let request = SuggestionRequest(search: SymbolCatalog.categorySearch(for: .init(notes: "got my cat’s teeth cleaned"),
            purchases: [], current: "Other", excluding: nil), query: "")
        let abstaining = CategorySuggestionEngine(available: { true }, resolve: { _, _, _, _ in nil })
        let unavailable = CategorySuggestionEngine(available: { false }, resolve: { _, _, _, _ in
            XCTFail("An unavailable model must not run")
            return nil
        })
        let refused = try await abstaining.suggestions(for: request)
        let fallback = try await unavailable.suggestions(for: request)
        XCTAssertTrue(refused.isEmpty)
        XCTAssertEqual(fallback.map(\.id), ["pet dental care", "veterinary care", "pets"])
    }

    func testCompletedServicesTemporaryAccessAndGiving() async throws {
        try XCTSkipUnless(OnDeviceGenerator.available, "Requires the installed on-device language model.")
        let cases: [(String, [String])] = [
            ("Borrowed the calculus book for the semester and have to give it back", ["textbook rental", "learning"]),
            ("Someone cleared all the leaves out of our rain gutters", ["gutter cleaning", "home repairs & maintenance"]),
            ("Someone stayed at our house to look after the cats while we were away", ["pet sitting", "pets"]),
            ("A monthly desk at the shared workspace downtown", ["coworking", "work expenses"]),
            ("Sent money to the local pantry that gives away meals", ["food bank", "donations", "giving"]),
            ("Planning to renew a domain someday", []),
            ("Looked up how much new mattresses cost, haven't bought one", [])
        ]
        for (note, expected) in cases {
            let search = SymbolCatalog.categorySearch(for: .init(notes: note), purchases: [], current: "Other", excluding: nil)
            let picks = try await CategorySuggestionEngine.shared.suggestions(for: .init(search: search, query: ""))
            let visible = search.results(matching: "", currentID: "other", generated: picks).suggested
            XCTAssertEqual(visible.first?.id, expected.first, note)
            XCTAssertTrue(Set(visible.map(\.id)).isSubset(of: expected), note)
        }
    }

    func testResolvedPurposeSurvivesTypingButNotAnEditedNote() async throws {
        actor Calls {
            var count = 0
            func increment() { count += 1 }
        }
        let calls = Calls()
        let engine = CategorySuggestionEngine(available: { true }, resolve: { note, choices, _, _ in
            await calls.increment()
            guard note.contains("suitcase"), let choice = choices.first(where: { $0.id == "baggage fees" }) else { return nil }
            return GroundedSuggestion(choice: choice, reason: note)
        })
        func request(_ note: String, _ query: String) -> SuggestionRequest {
            .init(search: SymbolCatalog.categorySearch(for: .init(notes: note), purchases: [], current: "Other", excluding: nil),
                  query: query)
        }
        let note = "They charged extra to check my suitcase"
        let first = try await engine.suggestions(for: request(note, ""))
        let prefix = try await engine.suggestions(for: request(note, "bag"))
        let conflict = try await engine.suggestions(for: request(note, "rent"))
        let changed = try await engine.suggestions(for: request("picked up something else", ""))
        let count = await calls.count
        XCTAssertEqual(first.map(\.id), ["baggage fees", "travel"])
        XCTAssertEqual(prefix, Array(first.prefix(1)))
        XCTAssertTrue(conflict.isEmpty)
        XCTAssertTrue(changed.isEmpty)
        XCTAssertEqual(count, 2)
    }

    func testDescriptiveTypedQueryIsSearchNotTransactionEvidence() async throws {
        let search = SymbolCatalog.categorySearch(for: .init(), purchases: [], current: nil, excluding: nil)
        let request = SuggestionRequest(search: search, query: "cat teeth")
        let engine = CategorySuggestionEngine.shared
        let picks = try await engine.suggestions(for: request)
        let related = try await engine.relatedMatches(for: request)
        let result = search.results(matching: request.query, currentID: "", generated: picks, relatedMatches: related)
        XCTAssertTrue(result.suggested.isEmpty)
        XCTAssertEqual(result.names.first?.id, "pet dental care")
    }

    func testCancelledResolutionCannotReplaceAnEditedNotesSuggestions() async throws {
        actor Gate {
            var suspended: CheckedContinuation<Void, Never>?
            var onStart: CheckedContinuation<Void, Never>?
            func pause() async {
                await withCheckedContinuation { continuation in
                    suspended = continuation
                    onStart?.resume()
                    onStart = nil
                }
            }
            func waitForStart() async {
                if suspended == nil { await withCheckedContinuation { onStart = $0 } }
            }
            func release() { suspended?.resume(); suspended = nil }
        }
        let gate = Gate()
        let old = "An earlier draft of this note"
        let new = "Changed the purpose to filing paperwork"
        let engine = CategorySuggestionEngine(available: { true }, resolve: { note, choices, _, _ in
            if note == old { await gate.pause() }
            let id = note == old ? "coffee" : "court fees"
            let choice = try XCTUnwrap(choices.first { $0.id == id })
            return GroundedSuggestion(choice: choice, reason: note)
        })
        func request(_ note: String, _ query: String = "") -> SuggestionRequest {
            .init(search: SymbolCatalog.categorySearch(for: .init(notes: note), purchases: [], current: nil, excluding: nil),
                  query: query)
        }
        let oldRequest = request(old)
        let pending = Task { try await engine.suggestions(for: oldRequest) }
        await gate.waitForStart()
        pending.cancel()
        let revised = try await engine.suggestions(for: request(new))
        await gate.release()
        do {
            _ = try await pending.value
            XCTFail("Superseded request should be cancelled")
        } catch is CancellationError { }
        let cached = try await engine.suggestions(for: request(new, "cour"))
        XCTAssertEqual(revised.first?.id, "court fees")
        XCTAssertEqual(cached.first?.id, "court fees")
    }

    func testExpenseScopeBeforeOfflineFallback() async throws {
        let engine = CategorySuggestionEngine(available: { false })
        for note in ["A friend told me they ordered new printer ink", "Combined charge for boots and allergy medicine",
                     "Moved funds between my checking accounts", "Separate expenses for veterinary care and lunch"] {
            let search = SymbolCatalog.categorySearch(for: .init(notes: note), purchases: [], current: nil, excluding: nil)
            let result = try await engine.suggestions(for: .init(search: search, query: ""))
            XCTAssertTrue(result.isEmpty, "\(note) returned \(result.map(\.id))")
        }
    }

    func testMerchantGenerationUsesAnEarlierPurchaseWithMatchingNotes() async throws {
        try XCTSkipUnless(OnDeviceGenerator.available && NLEmbedding.sentenceEmbedding(for: .english) != nil,
                          "Requires the installed local sentence model and available on-device Apple Intelligence.")
        let date = Date(timeIntervalSince1970: 1_000_000)
        let prior = Purchase(merchant: "Field Supply", cents: 2499, category: "Sports gear", pocket: .treats,
                             date: date, notes: "Youth ice hockey stick", accountID: BankAccount.manualID)
        var search = PurchaseSuggestionSearch.merchantHistory(purchases: [prior])
        search.draft = TransactionEvidence(notes: "Replacement youth ice hockey stick", cents: 2499)
        let request = SuggestionRequest(search: search, query: "ice hockey stick")
        XCTAssertTrue(search.merchantCompletions(matching: request.query, generated: []).isEmpty)
        let result = try await LocalSentenceIndex.shared.retrieve(request)
        let retrieved = try XCTUnwrap(result)
        XCTAssertEqual(retrieved.choices.map(\.name), ["Field Supply"])
        let picks = try await OnDeviceGenerator.generate(from: retrieved)
        XCTAssertEqual(search.merchantCompletions(matching: request.query, generated: picks).map(\.name), ["Field Supply"])
    }
}
