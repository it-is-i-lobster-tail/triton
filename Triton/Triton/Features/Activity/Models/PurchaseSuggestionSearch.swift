import Foundation

enum PurchaseSuggestionSearch {
    static func envelopeChoice(_ pocket: Pocket) -> SuggestionChoice {
        SuggestionChoice(id: pocket.rawValue, name: pocket.title, description: pocket.group.title,
                         symbol: pocket.symbol)
    }

    static func accountChoice(_ account: BankAccount) -> SuggestionChoice {
        let description = [account.kind.rawValue, account.institution].filter { !$0.isEmpty }.joined(separator: " · ")
        return SuggestionChoice(id: account.id.uuidString, name: account.name, description: description,
                                symbol: account.kind.symbolName)
    }

    static func funding(for draft: TransactionEvidence, purchases: [Purchase], envelopes: [Pocket] = Pocket.builtIns,
                        excluding id: UUID?) -> SuggestionSearch {
        let spendingPockets = envelopes.filter { $0.group.isSpending }
        let history = purchases.map {
            assignment(for: $0, choiceID: $0.pocket.rawValue, related: $0.category)
        }
        return SuggestionSearch(field: "funding source", choices: spendingPockets.map(envelopeChoice),
                                draft: draft, history: history, excluding: id)
    }

    static func account(for draft: TransactionEvidence, purchases: [Purchase],
                        accounts: [BankAccount], excluding id: UUID?) -> SuggestionSearch {
        let history = purchases.map {
            assignment(for: $0, choiceID: $0.accountID.uuidString, related: accountContext(pocket: $0.pocket, category: $0.category))
        }
        return SuggestionSearch(field: SuggestionSearch.paymentAccountField, choices: accounts.map(accountChoice),
                                draft: draft, history: history, excluding: id)
    }

    static func accountContext(pocket: Pocket?, category: String?) -> String? {
        let parts = [pocket?.title, category].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    static func merchantHistory(purchases: [Purchase]) -> SuggestionSearch {
        var choices: [SuggestionChoice] = []
        var seen: Set<String> = []
        var history: [PastAssignment] = []
        for purchase in purchases {
            let name = purchase.merchant.trimmingCharacters(in: .whitespacesAndNewlines)
            let id = SuggestionText.folded(name)
            guard !id.isEmpty else { continue }
            if seen.insert(id).inserted { choices.append(SuggestionChoice(id: id, name: name)) }
            history.append(PastAssignment(transactionID: purchase.id, choiceID: id,
                                          evidence: TransactionEvidence(notes: purchase.notesText,
                                                                        relatedChoiceID: purchase.pocket.rawValue,
                                                                        cents: purchase.cents, date: purchase.date,
                                                                        category: purchase.category)))
        }
        return SuggestionSearch(field: SuggestionSearch.merchantField, choices: choices, draft: .init(), history: history)
    }

    private static func assignment(for purchase: Purchase, choiceID: String, related: String?) -> PastAssignment {
        PastAssignment(transactionID: purchase.id, choiceID: choiceID,
                       evidence: TransactionEvidence(merchant: purchase.merchant, notes: purchase.notesText,
                                                     relatedChoiceID: related, cents: purchase.cents, date: purchase.date))
    }
}
