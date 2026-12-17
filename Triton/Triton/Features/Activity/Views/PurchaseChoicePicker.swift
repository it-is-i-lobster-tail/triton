import SwiftUI

struct PurchaseChoicePicker: View {
    enum Field {
        case category, funding, account, transferEnvelope

        var title: String {
            switch self {
            case .category: "Category"
            case .funding: "Funding From"
            case .account: "Account"
            case .transferEnvelope: "Envelope"
            }
        }

        var choicesName: String {
            switch self {
            case .category: "categories"
            case .funding, .transferEnvelope: "envelopes"
            case .account: "accounts"
            }
        }

        var prompt: String {
            switch self {
            case .category: "Choose a category"
            case .funding: "Choose an envelope"
            case .account: "Choose an account"
            case .transferEnvelope: "None"
            }
        }

        var symbol: String {
            switch self {
            case .category: "tag"
            case .funding, .transferEnvelope: "envelope"
            case .account: "building.columns"
            }
        }

        var identifier: String {
            switch self {
            case .category: "category"
            case .funding: "purchase-pocket"
            case .account: "purchase-account"
            case .transferEnvelope: "transfer-envelope"
            }
        }

        var columnCount: Int { self == .category ? 4 : 2 }

        var suggestionField: SuggestionField? {
            switch self {
            case .category: .category
            case .funding: .envelope
            case .account: .account
            case .transferEnvelope: nil
            }
        }
    }

    let field: Field
    let current: SuggestionChoice?
    let viewportHeight: CGFloat?
    let search: () -> SuggestionSearch
    let choose: (SuggestionChoice) -> Void
    var clear: (() -> Void)? = nil
    /// Reports whether the choice took the top suggestion, so the editor can log it.
    var record: ((SuggestionOutcome) -> Void)? = nil

    @State private var isPresented = false
    @State private var fieldBottom: CGFloat = 0

    var body: some View {
        Button {
            isPresented = true
        } label: {
            HStack {
                Label(current?.name ?? field.prompt, systemImage: current?.pickerSymbol ?? field.symbol)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "chevron.down").font(.caption2)
            }
            .contentShape(Rectangle())
        }
        .accessibilityLabel(field.title)
        .accessibilityValue(current?.name ?? field.prompt)
        .accessibilityIdentifier(field.identifier)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.frame(in: .named("activityInspector")).maxY
        } action: { fieldBottom = $0 }
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            let available = viewportHeight.map { max(60, $0 - fieldBottom - 76) } ?? 240
            PurchaseChoicePopover(field: field, search: search(), currentID: current?.id ?? "",
                                  maximumHeight: min(360, available), clear: clear.map { action in
                {
                    action()
                    isPresented = false
                }
            }) { choice, top in
                choose(choice)
                if let suggestionField = field.suggestionField {
                    record?(SuggestionOutcome(field: suggestionField, chosen: choice.id, top: top))
                }
                isPresented = false
            }
            .onExitCommand { isPresented = false }
        }
    }
}

private struct PurchaseChoicePopover: View {
    private struct Job: Equatable {
        let request: SuggestionRequest
        let available: Bool
    }

    let field: PurchaseChoicePicker.Field
    let search: SuggestionSearch
    let currentID: String
    let maximumHeight: CGFloat
    let clear: (() -> Void)?
    /// The chosen entry, and the top suggestion that was on screen when it was chosen.
    let choose: (SuggestionChoice, GroundedSuggestion?) -> Void

    @State private var query = ""
    @State private var response: (job: Job, picks: [GroundedSuggestion])?
    @State private var ranked: (job: Job, choices: [SuggestionChoice])?
    @FocusState private var searchFocused: Bool
    @FocusState private var focusedSuggestion: String?
    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 4), count: field.columnCount)
    }

    var body: some View {
        let usesSemanticSearch = field == .transferEnvelope
        let job = Job(request: SuggestionRequest(search: search, query: query),
                      available: field != .category && !usesSemanticSearch && SuggestionPipeline.onDevice.isAvailable())
        let picks = response?.job == job ? response?.picks ?? [] : []
        let semantic = ranked?.job == job ? ranked?.choices ?? [] : []
        let results = usesSemanticSearch
            ? SuggestionResults(suggested: [], names: search.rankedMatches(query, semantic: semantic))
            : search.results(matching: query, currentID: currentID, generated: picks, relatedMatches: semantic)
        let focusedReason = results.suggested.first { $0.id == focusedSuggestion }?.reason
        VStack(spacing: 10) {
            TextField("Search \(field.choicesName)", text: $query)
                .textFieldStyle(.roundedBorder)
                .focused($searchFocused)
                .accessibilityIdentifier(field.identifier + "-search")
            ScrollViewReader { scroll in
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 6) {
                        if !results.suggested.isEmpty {
                            Text(field == .category && results.suggested.count == 1 && results.suggested.first?.supportsAlternatives == false
                                 ? "Possible match" : "Suggested")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .accessibilityAddTraits(.isHeader)
                            LazyVGrid(columns: columns, spacing: 4) {
                                ForEach(results.suggested) { suggestion in
                                    let leadsGroup = field == .category && results.suggested.count > 1
                                        && results.suggested.first?.id == suggestion.id
                                    tile(suggestion.choice, suggested: true, top: results.suggested.first)
                                        .fontWeight(leadsGroup ? .semibold : nil)
                                        .help(suggestion.reason)
                                        .accessibilityHint(leadsGroup ? "Top match. \(suggestion.reason)" : suggestion.reason)
                                        .focused($focusedSuggestion, equals: suggestion.id)
                                }
                            }
                            if let focusedReason {
                                Text(focusedReason).font(.caption).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Divider()
                        }
                        if !results.names.isEmpty {
                            LazyVGrid(columns: columns, spacing: 4) {
                                ForEach(results.names) { tile($0, suggested: false, top: results.suggested.first) }
                            }
                        } else if results.suggested.isEmpty {
                            Text("No matching \(field.choicesName)").foregroundStyle(.secondary).padding()
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(4)
                    .id("choice-results")
                }
                .onChange(of: query) { scroll.scrollTo("choice-results", anchor: .top) }
            }
            .frame(height: min(maximumHeight, gridHeight(results) + (focusedReason == nil ? 0 : 36)))
            if let clear {
                Button("None", action: clear)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier(field.identifier + "-clear")
            }
        }
        .padding(12)
        .frame(width: 304)
        .task(id: job) {
            if field == .category {
                do {
                    let picks = try await CategorySuggestionEngine.shared.suggestions(for: job.request)
                    let related = try await CategorySuggestionEngine.shared.relatedMatches(for: job.request)
                    try Task.checkCancellation()
                    response = (job, picks)
                    ranked = (job, related)
                } catch { }
                return
            }
            if usesSemanticSearch {
                guard job.request.hasRetrievalEvidence else { return }
                do {
                    try await Task.sleep(for: .milliseconds(300))
                    let result = try await LocalSentenceIndex.shared.retrieve(job.request)
                    try Task.checkCancellation()
                    ranked = (job, result?.choices ?? [])
                } catch { }
                return
            }
            let history = SuggestionPipeline.merchantSuggestions(for: job.request)
            response = (job, history)
            guard job.available else { return }
            if !job.request.query.isEmpty {
                do { try await Task.sleep(for: .milliseconds(300)) }
                catch { return }
            }
            let picks = await SuggestionPipeline.onDevice.suggestions(for: job.request)
            guard !Task.isCancelled else { return }
            response = (job, picks.isEmpty ? history : picks)
        }
        .onAppear {
            query = ""
            searchFocused = true
        }
    }

    private func gridHeight(_ results: SuggestionResults) -> CGFloat {
        let count = field.columnCount
        let rows = (results.suggested.count + count - 1) / count + (results.names.count + count - 1) / count
        let sectionHeight: CGFloat = results.suggested.isEmpty ? 0 : 30
        return CGFloat(max(1, rows) * 60) + 4 + sectionHeight
    }

    private func tile(_ choice: SuggestionChoice, suggested: Bool, top: GroundedSuggestion?) -> some View {
        Button {
            choose(choice, top)
        } label: {
            VStack(spacing: 2) {
                Image(systemName: choice.pickerSymbol)
                    .font(.system(size: 16))
                Text(choice.name)
                    .font(.caption)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 48)
        }
        .buttonStyle(.bordered)
        .tint(choice.id == currentID ? Ink.forest : nil)
        .accessibilityLabel(choice.name)
        .accessibilityAddTraits(choice.id == currentID ? .isSelected : [])
        .accessibilityIdentifier((suggested ? "suggested-" : "") + field.identifier + "-" + choice.id)
    }
}

private extension SuggestionChoice {
    var pickerSymbol: String { symbol ?? SymbolCatalog.symbol(forCategory: name) }
}
