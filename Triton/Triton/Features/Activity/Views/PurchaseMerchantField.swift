import SwiftUI

struct PurchaseMerchantField: View {
    let budget: Budget
    @Binding var merchant: String
    @FocusState.Binding var focused: Bool
    let evidence: TransactionEvidence

    @State private var history: SuggestionSearch?
    @State private var response: (request: SuggestionRequest, picks: [GroundedSuggestion])?

    var body: some View {
        let request = focused ? suggestionRequest(matching: merchant) : nil
        let picks = response?.request == request ? response?.picks ?? [] : []
        let completions = request?.search.merchantCompletions(matching: merchant, generated: picks) ?? []
        TextField("Where did you shop?", text: $merchant)
            .accessibilityLabel("Merchant")
            .accessibilityIdentifier("purchase-merchant")
            .focused($focused)
            .textInputSuggestions(completions.filter { $0.name != merchant }) { choice in
                Text(choice.name)
                    .accessibilityIdentifier("merchant-suggestion-" + choice.id)
                    .textInputCompletion(choice.name)
            }
            .task {
                history = PurchaseSuggestionSearch.merchantHistory(purchases: budget.recentPurchasesForMerchantSuggestions())
            }
            .task(id: request) {
                guard let request, request.hasRetrievalEvidence, SuggestionPipeline.onDevice.isAvailable(),
                      !completions.contains(where: { $0.name == request.query }) else { return }
                do { try await Task.sleep(for: .milliseconds(300)) }
                catch { return }
                let picks = await SuggestionPipeline.onDevice.suggestions(for: request)
                guard !Task.isCancelled else { return }
                response = (request, picks)
            }
    }

    private func suggestionRequest(matching query: String) -> SuggestionRequest? {
        guard var search = history else { return nil }
        search.draft = evidence
        return SuggestionRequest(search: search, query: query)
    }
}
