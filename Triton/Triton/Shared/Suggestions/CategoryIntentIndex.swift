import Foundation

struct CategoryIntentIndex: Sendable {
    static let catalog = CategoryIntentIndex(choices: SymbolCatalog.publicChoices)

    struct Decision {
        var candidates: [String] = []
        var suggestion: GroundedSuggestion?
        var needsNoteResolution = false
        var lessSupportedAlternatives: Set<String> = []
    }

    private struct Document: Sendable {
        let name: Set<String>
        let terms: Set<String>

        init(_ choice: SuggestionChoice) {
            name = Set(tokens(choice.name))
            terms = name.union(tokens(choice.description)).union(choice.aliases.flatMap(tokens))
        }
    }

    private struct Hit {
        let choice: SuggestionChoice
        let score: Double
        let matched: Set<String>
        let historyMatch: Bool
    }

    private let documents: [String: Document]
    private let weights: [String: Double]
    private static let ignored = Set("a an and are as at be before bought buy buying by charge charges cost did do for from gave get got had has have i in into is it its just me my of on one only or our paid payment pick picked purchase purchased receipt replacement s so some that the their them there these they this to up was we were what with would your new old after way back thing things t".split(separator: " ").map(String.init))
    private static let forms: [String: String] = [
        "cleaning":"clean", "cleaned":"clean", "cleanings":"clean", "teeth":"tooth",
        "changed":"change", "changing":"change", "swapped":"swap",
        "brewed":"brew", "brewing":"brew", "grinding":"grind", "parking":"park",
        "metered":"meter", "renewed":"renewal", "leaking":"leak", "leaked":"leak", "lockouts":"lockout",
        "kitties":"cat", "kitten":"cat", "kitty":"cat", "puppy":"dog", "pup":"dog"
    ]
    private static let metadata = Set("monday tuesday wednesday thursday friday saturday sunday yesterday today transaction card statement amount charge debit credit automatic".split(separator: " ").map(String.init))
    private static let expansion: [String: [String]] = [
        "cat":["pet"], "dog":["pet"], "rabbit":["pet"], "animal":["pet"],
        "tooth":["dental"], "dentist":["dental"], "hygienist":["dental"], "vet":["veterinary","pet"],
        "insulin":["medication","prescription"], "refill":["prescription"],
        "curbside":["street"], "meter":["park"], "kibble":["food"],
        "tram":["transit"], "subway":["transit"], "fare":["transportation"],
        "washer":["laundry","machine"], "quarter":["coin"], "trouser":["clothing"], "shortened":["hemming"],
        "locked":["lockout"], "key":["lock"], "film":["movie","cinema"],
        "meds":["medication"], "leak":["plumbing"], "pipe":["plumbing"], "tuition":["school"], "latte":["coffee"], "espresso":["coffee"]
    ]

    init(choices: [SuggestionChoice]) {
        let indexed = Dictionary(uniqueKeysWithValues: choices.map { ($0.id, Document($0)) })
        documents = indexed
        var frequency: [String: Int] = [:]
        for doc in indexed.values {
            for term in doc.terms { frequency[term, default: 0] += 1 }
        }
        weights = frequency.mapValues { min(6, log(1 + Double(choices.count) / Double($0))) }
    }

    private static func tokens(_ text: String) -> [String] {
        SuggestionText.folded(text).split { !$0.isLetter && !$0.isNumber }.compactMap { piece in
            let word = String(piece)
            guard word.count > 1, !ignored.contains(word), !word.allSatisfy(\.isNumber) else { return nil }
            if let form = forms[word] { return form }
            if word.count > 4, word.hasSuffix("ies") { return String(word.dropLast(3)) + "y" }
            if word.count > 3, word.hasSuffix("s"), !word.hasSuffix("ss"), !word.hasSuffix("us") {
                return String(word.dropLast())
            }
            return word
        }
    }

    private static func supportedClause(_ note: String) -> String? {
        let folded = SuggestionText.folded(note).replacingOccurrences(of: "’", with: "'")
        let words = Set(folded.split { !$0.isLetter }.map(String.init))
        let coordinated = !words.isDisjoint(with: ["and", "plus"])
        let bundle = !words.isDisjoint(with: ["combines", "combined", "covers", "combining", "unrelated"])
            || folded.range(of: #"\b(?:two|several|multiple) (?:items|things|purchases|payments|expenses)\b"#, options: .regularExpression) != nil
        let reported = !words.isDisjoint(with: ["heard", "story", "comment", "says", "said", "told", "rumor"])
        let personalPayment = folded.range(of: #"\b(?:i|we) (?:bought|ordered|paid|hired|purchased)\b"#, options: .regularExpression) != nil
        let moneyMovement = !words.isDisjoint(with: ["moved", "moving", "shifting", "shifted", "transferred", "transferring"])
            && !words.isDisjoint(with: ["accounts", "account", "checking", "savings"])
            && words.isDisjoint(with: ["fee", "fees", "commission"])
        guard !(coordinated && bundle), !(reported && !personalPayment), !moneyMovement else { return nil }
        guard !folded.contains("?"),
              words.isDisjoint(with: ["refund", "refunded", "reimbursed", "estimate", "quote", "budgeted", "planned", "split"]),
              folded.range(of: #"\b(?:multiple|different|separate|mixed|unrelated|distinct)\s+(?:purposes?|expenses?|purchases?|bills?|transactions?)\b"#,
                           options: .regularExpression) == nil,
              !["saving for", "might buy", "thinking about", "going to buy", "planning to", "plan to", "hoping to", "might get", "can't separate", "cannot separate",
                "can't tell", "can't recall", "can't remember", "told me", "not my transaction"].contains(where: folded.contains),
              folded.range(of: #"^(?:my|our) (?:co-?worker|neighbor|friend|colleague|roommate) (?:says|said|gets|bought|spent|paid)\b"#,
                           options: .regularExpression) == nil else { return nil }
        // A trailing purpose exclusion can disambiguate an affirmative receipt.
        let receipt: String
        if let exclusion = note.range(of: #",\s+not for\s+"#, options: [.regularExpression, .caseInsensitive]),
           !words.isDisjoint(with: ["bought", "paid", "purchased", "charged", "ordered"]) {
            receipt = String(note[..<exclusion.lowerBound])
        } else {
            receipt = note
        }
        let pieces = receipt.components(separatedBy: CharacterSet(charactersIn: ";.!?\n"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        func unsupported(_ text: String) -> Bool {
            let words = Set(SuggestionText.folded(text).split { !$0.isLetter }.map(String.init))
            return !words.isDisjoint(with: ["not","no","never","didn","don","wasn","weren","haven","hasn","hadn","wouldn","couldn","mistake","maybe","forgot","forget","or","possibly","unsure"])
        }
        guard let last = pieces.last, !unsupported(last) else { return nil }
        return pieces.dropLast().allSatisfy(unsupported) ? last : nil
    }

    private static func merchantKey(_ text: String) -> String {
        let name = SuggestionText.folded(text)
        if let marker = name.lastIndex(of: "#") {
            let suffix = name[name.index(after: marker)...].trimmingCharacters(in: .whitespaces)
            if !suffix.isEmpty, suffix.allSatisfy(\.isNumber) {
                return String(name[..<marker]).trimmingCharacters(in: .whitespaces)
            }
        }
        return name
    }

    func decide(_ request: SuggestionRequest) throws -> Decision {
        try Task.checkCancellation()
        let draft = request.search.draft.bounded
        let query = SuggestionText.folded(request.query)
        let choices = request.search.choices
        let key = Self.merchantKey(draft.merchant)
        let merchantRows = key.isEmpty ? [] : request.search.history.filter {
            Self.merchantKey($0.evidence.merchant) == key
        }
        if draft.notes.isEmpty {
            let labels = Set(merchantRows.map(\.choiceID))
            guard labels.count == 1, let label = labels.first,
                  let choice = choices.first(where: { $0.id == label }) else { return Decision() }
            let typed = query.count >= 2 && SuggestionText.folded(choice.name).hasPrefix(query)
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 0)!
            let months = Set(merchantRows.compactMap { row in
                row.evidence.date.map { calendar.dateComponents([.year,.month], from: $0) }
            })
            guard typed || (query.isEmpty && merchantRows.count >= 3 && months.count >= 2) else { return Decision() }
            let reason = "You chose \(choice.name) for \(merchantRows.count) of \(merchantRows.count) prior purchases at \(draft.merchant)."
            return Decision(candidates: [label], suggestion: GroundedSuggestion(choice: choice, reason: reason))
        }
        guard let clause = Self.supportedClause(draft.notes) else { return Decision() }
        let terms = Set(Self.tokens(clause))
        guard !terms.subtracting(Self.metadata).isEmpty else { return Decision() }
        let normalized = SuggestionText.folded(clause)
        let matchingRows = terms.count < 2 ? [] : request.search.history.filter { row in
            !row.evidence.notes.isEmpty && SuggestionText.folded(row.evidence.bounded.notes) == normalized
        }
        if matchingRows.count >= 2, Set(matchingRows.map(\.choiceID)).count == 1,
           let choice = choices.first(where: { $0.id == matchingRows[0].choiceID }) {
            guard query.isEmpty || SuggestionText.folded(choice.name).contains(query) else { return Decision() }
            let reason = "You used \(choice.name) for \(matchingRows.count) prior purchases with matching notes."
            return Decision(candidates: [choice.id], suggestion: GroundedSuggestion(choice: choice, reason: reason))
        }
        if let exact = choices.first(where: { $0.id == normalized }),
           query.isEmpty || normalized.contains(query) {
            return Decision(candidates: [exact.id], suggestion: GroundedSuggestion(choice: exact, reason: "Your note says “\(clause)”."))
        }
        var neighbors: [String: Set<String>] = [:]
        for row in merchantRows {
            guard let prior = Self.supportedClause(row.evidence.bounded.notes) else { continue }
            let priorTerms = Set(Self.tokens(prior))
            let common = priorTerms.intersection(terms)
            if common.count >= 2, common.count * 2 >= priorTerms.union(terms).count { neighbors[row.choiceID, default: []].formUnion(common) }
        }
        var hits: [Hit] = []
        for choice in choices {
            try Task.checkCancellation()
            let doc = documents[choice.id] ?? Document(choice)
            var matched: Set<String> = []
            var score = 0.0
            for term in terms {
                let signals = [term] + (Self.expansion[term] ?? [])
                var best = 0.0
                for signal in signals where doc.terms.contains(signal) {
                    let weight = weights[signal] ?? 5
                    let value = weight * (doc.name.contains(signal) ? 1.6 : 1) * (term == signal ? 1 : 0.8)
                    best = max(best, value)
                }
                if best > 0 { matched.insert(term); score += best }
            }
            let shared = neighbors[choice.id] ?? []
            score += min(8, Double(shared.count) * 3.5)
            matched.formUnion(shared)
            if !matched.isEmpty {
                hits.append(Hit(choice: choice, score: score, matched: matched, historyMatch: !shared.isEmpty))
            }
        }
        hits.sort { $0.score == $1.score ? $0.choice.id < $1.choice.id : $0.score > $1.score }
        var decision = Decision(candidates: Array(hits.prefix(12).map(\.choice.id)))
        decision.needsNoteResolution = true
        guard let top = hits.first, top.matched.count >= 2,
              query.isEmpty || SuggestionText.folded(top.choice.name).contains(query),
              top.score >= 9 else { return decision }
        let rival = hits.dropFirst().first?.score ?? 0
        guard top.score - rival >= 1.5 else { return decision }
        let reason = top.historyMatch ? "Your note “\(clause)” matches a previous \(top.choice.name) purchase at \(draft.merchant)." : "Your note mentions “\(clause)”. \(top.choice.description)"
        decision.suggestion = GroundedSuggestion(choice: top.choice, reason: reason)
        if top.matched.count >= 3 {
            decision.lessSupportedAlternatives = Set(hits.dropFirst().filter {
                $0.matched.count >= 2 && $0.matched.isStrictSubset(of: top.matched)
            }.map(\.choice.id))
        }
        return decision
    }
}

actor CategorySuggestionEngine {
    static let shared = CategorySuggestionEngine()
    typealias Resolver = @Sendable (String, [SuggestionChoice], [String], [String: String]) async throws -> GroundedSuggestion?
    private let available: @Sendable () -> Bool
    private let resolve: Resolver

    private struct MemoResult {
        let note: String
        let choices: [SuggestionChoice]
        let candidates: [String]
        let pick: GroundedSuggestion?
    }

    private var lastResult: MemoResult?

    init(available: @escaping @Sendable () -> Bool = { OnDeviceGenerator.available },
         resolve: @escaping Resolver = { try await CategoryNoteResolver.resolve(note: $0, choices: $1, shortlist: $2, topicsByID: $3) }) {
        self.available = available
        self.resolve = resolve
    }

    func suggestions(for request: SuggestionRequest) async throws -> [GroundedSuggestion] {
        try Task.checkCancellation()
        guard request.hasRetrievalEvidence else { return [] }
        let note = request.search.draft.bounded.notes
        let query = SuggestionText.folded(request.query)
        let decision = try CategoryIntentIndex.catalog.decide(note.isEmpty ? request : SuggestionRequest(search: request.search, query: ""))
        let uncheckedScope = decision.needsNoteResolution && CategoryNoteResolver.needsScopeCheck(note)
        let fallback = CategoryAlternatives.ranked(uncheckedScope ? nil : decision.suggestion, choices: request.search.choices, query: query)
        guard decision.needsNoteResolution, available() else { return fallback }
        func compatible(_ resolved: GroundedSuggestion?) -> [GroundedSuggestion] {
            guard let resolved else { return [] }
            if decision.lessSupportedAlternatives.contains(resolved.id), var lexical = decision.suggestion {
                lexical.supportsAlternatives = false
                return CategoryAlternatives.ranked(lexical, choices: request.search.choices, query: query)
            }
            return CategoryAlternatives.ranked(resolved, choices: request.search.choices, query: query)
        }
        if let lastResult, lastResult.note == note, lastResult.candidates == decision.candidates,
           lastResult.choices == request.search.choices {
            return compatible(lastResult.pick)
        }
        guard query.isEmpty else { return fallback }
        do {
            let resolved = try await resolve(note, request.search.choices, decision.candidates, SymbolCatalog.topicsByID)
            try Task.checkCancellation()
            lastResult = MemoResult(note: note, choices: request.search.choices, candidates: decision.candidates, pick: resolved)
            return compatible(resolved)
        } catch {
            try Task.checkCancellation()
            return Array(fallback.prefix(1))
        }
    }

    func relatedMatches(for request: SuggestionRequest) throws -> [SuggestionChoice] {
        let text = SuggestionText.bookends(request.query, limit: 180)
        guard text.split(whereSeparator: \.isWhitespace).count >= 2 else { return [] }
        let lookup = SuggestionSearch(field: request.search.field, choices: request.search.choices,
                                      draft: .init(notes: text), history: [])
        return try CategoryIntentIndex.catalog.decide(.init(search: lookup, query: "")).suggestion.map { [$0.choice] } ?? []
    }
}
