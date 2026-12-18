import Charts
import SwiftUI

private enum ActivityField: Hashable {
    case transactionSearch, categorySearch, startDate, endDate, minimum, maximum, transactionNotes
}

struct ActivityView: View {
    @FocusState private var focusedField: ActivityField?
    private enum Grouping: String, CaseIterable {
        case recent = "Date", category = "Category", envelope = "Envelope", account = "Account"
    }

    private struct TransactionSection: Identifiable {
        let id: String
        let title: String
        let entries: [TransactionEntry]
    }

    private typealias SortColumn = TransactionSortColumn

    private struct ColumnLayout {
        let fields: [SortColumn]
        let widths: [SortColumn: CGFloat]
        let minimums: [SortColumn: CGFloat]
        let spacing: CGFloat
        let spare: CGFloat

        init(width: CGFloat, expanded: Bool, shares: [SortColumn: CGFloat]?) {
            fields = expanded ? [.date, .merchant, .category, .envelope, .notes, .account, .amount]
                              : [.date, .merchant, .notes, .account, .amount]
            spacing = width < 340 ? 5 : 10
            // Row insets, the disclosure chevron, and the gaps between cells.
            let available = max(0, width - 22 - CGFloat(fields.count) * spacing)
            let limits: [SortColumn: CGFloat] = [.date: 40, .merchant: 48, .category: 52,
                                                  .envelope: 54, .notes: 44, .account: 88, .amount: 70]
            let minimumTotal = fields.reduce(CGFloat.zero) { $0 + limits[$1, default: 0] }
            let scale = min(1, available / minimumTotal)
            minimums = limits.mapValues { $0 * scale }
            spare = max(0, available - minimumTotal)
            let weights: [SortColumn: CGFloat] = expanded
                ? [.date: 0.06, .merchant: 0.23, .category: 0.13, .envelope: 0.14, .notes: 0.19, .account: 0.18, .amount: 0.07]
                : [.date: 0.08, .merchant: 0.43, .notes: 0.23, .account: 0.19, .amount: 0.07]
            let extra = spare
            widths = minimums.merging((shares ?? weights).mapValues { $0 * extra }, uniquingKeysWith: +)
        }
    }

    @State private var columnShares: [Bool: [SortColumn: CGFloat]] = [:]
    @State private var dragStart: ColumnLayout?

    @State private var sortColumn = SortColumn.date
    @State private var sortOrder = SortOrder.reverse

    let budget: Budget
    let month: BudgetMonth
    let isSelected: Bool
    @Binding var accountID: UUID?
    let present: (PlanSheet) -> Void
    @State private var expandedSections: [Grouping: Set<String>] = [:]
    @State private var grouping = Grouping.recent
    @State private var query = ""
    @State private var expandsColumns = false
    private enum Pane: Equatable {
        case filters
        case transaction(Purchase.ID)
    }

    @State private var pane: Pane?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var usesStartDate = false
    @State private var usesEndDate = false
    @State private var startDate: Date
    @State private var endDate: Date
    @State private var usesMinimum = false
    @State private var usesMaximum = false
    @State private var minimumAmount = ""
    @State private var maximumAmount = ""

    @State private var selectedCategories: Set<String> = []
    @State private var categoryQuery = ""
    @State private var hoveredCategory: String?

    init(budget: Budget, month: BudgetMonth, isSelected: Bool,
         accountID: Binding<UUID?>, initialPurchaseID: Purchase.ID? = nil,
         present: @escaping (PlanSheet) -> Void) {
        self.budget = budget
        self.month = month
        self.isSelected = isSelected
        _accountID = accountID
        self.present = present
        _pane = State(initialValue: initialPurchaseID.map(Pane.transaction))
        _startDate = State(initialValue: budget.defaultEntryDate(for: month))
        _endDate = State(initialValue: budget.defaultEntryDate(for: month))
    }

    private var minimumCents: Int? { usesMinimum ? parseCents(minimumAmount) : nil }
    private var maximumCents: Int? { usesMaximum ? parseCents(maximumAmount) : nil }

    private var amountMessage: String? {
        if (!minimumAmount.isEmpty && parseCents(minimumAmount) == nil)
            || (!maximumAmount.isEmpty && parseCents(maximumAmount) == nil) {
            return "Enter a dollar amount, such as 25.50."
        }
        if let minimumCents, let maximumCents, minimumCents > maximumCents {
            return "Maximum must be at least the minimum."
        }
        return nil
    }

    private var hasFilters: Bool {
        accountID != nil || usesStartDate || usesEndDate || minimumCents != nil || maximumCents != nil || !selectedCategories.isEmpty
    }

    private func entriesInRange(_ entries: [TransactionEntry]) -> [TransactionEntry] {
        guard usesStartDate || usesEndDate || usesMinimum || usesMaximum else { return entries }
        let calendar = Calendar.current
        let minimum = usesMinimum ? minimumCents : nil
        let maximum = usesMaximum ? maximumCents : nil
        return entries.filter {
            $0.matches(from: usesStartDate ? startDate : nil, through: usesEndDate ? endDate : nil,
                       minimum: minimum, maximum: maximum, calendar: calendar)
        }
    }

    private func sections(_ inRange: [TransactionEntry], accountNames: [UUID: String]) -> [TransactionSection] {
        let matching = selectedCategories.isEmpty && query.isEmpty ? inRange : inRange.filter {
            (selectedCategories.isEmpty || selectedCategories.contains($0.category))
                && $0.matchesSearch(query, accountNames: accountNames)
        }
        let records = sortColumn.sorted(matching, order: sortOrder, accountNames: accountNames)
        if grouping == .recent {
            return records.isEmpty ? [] : [TransactionSection(id: "", title: "", entries: records)]
        }

        let groups = Dictionary(grouping: records) { item in
            switch grouping {
            case .recent: ""
            case .category: item.category
            case .envelope: item.pocket?.title ?? "No envelope"
            case .account: item.accountID.uuidString
            }
        }
        let sortsGroupNames = (grouping == .category && sortColumn == .category)
            || (grouping == .envelope && sortColumn == .envelope)
            || (grouping == .account && sortColumn == .account)
        let nameOrder: ComparisonResult = sortsGroupNames && sortOrder == .reverse ? .orderedDescending : .orderedAscending
        return groups.map { id, entries in
            let title = grouping == .account
                ? (entries.first.flatMap { accountNames[$0.accountID] } ?? TransactionEntry.unknownAccount)
                : id
            return TransactionSection(id: id, title: title, entries: entries)
        }.sorted { lhs, rhs in
            let comparison = lhs.title.localizedStandardCompare(rhs.title)
            return comparison == .orderedSame ? lhs.id < rhs.id : comparison == nameOrder
        }
    }

    private let filterPaneWidth: CGFloat = 300
    private let filterPaneInset: CGFloat = 12

    var body: some View {
        let entries = budget.transactionEntries(for: month)
        let displayedPane = isSelected ? pane : nil
        let displayEntries = TransactionEntry.entriesForDisplay(entries, account: accountID,
                                                                 groupedByAccount: grouping == .account)
        let inRange = entriesInRange(displayEntries)
        let accounts = Dictionary(uniqueKeysWithValues: budget.accounts.map { ($0.id, $0.name) })
        activityList(sections: sections(inRange, accountNames: accounts), accountNames: accounts)
            .padding(.trailing, displayedPane != nil ? filterPaneWidth + filterPaneInset : 0)
            .overlay(alignment: .trailing) {
                ZStack(alignment: .trailing) {
                    if let pane = displayedPane {
                        activityScrollView { viewport in
                            switch pane {
                            case .filters:
                                filterPane(inRange: inRange, hasEntries: !entries.isEmpty)
                            case .transaction(let id):
                                if let purchase = budget.purchase(withID: id) {
                                    VStack(alignment: .leading, spacing: 0) {
                                        PurchaseEditor(budget: budget, original: purchase,
                                                       autosaves: true, viewportHeight: viewport.height) {
                                            showPane(nil)
                                        }
                                            .id(id)
                                        Divider()
                                        refundActions(for: purchase)
                                        Divider()
                                        MonthlySpendingChart(purchase: purchase, entries: entries,
                                                             fundingPlan: budget.planned(purchase.pocket))
                                            .id(id)
                                            .transition(.identity)
                                            .transaction { $0.animation = nil }
                                            .padding(20)
                                        Divider()
                                        transactionNotes(purchase)
                                    }
                                } else {
                                    ContentUnavailableView("Purchase unavailable", systemImage: "receipt")
                                }
                            }
                        }
                            .coordinateSpace(name: "activityInspector")
                            .safeAreaBar(edge: .top, spacing: 0) {
                                HStack {
                                    Text(pane == .filters ? "Filters" : "Transaction").font(.headline)
                                    Spacer()
                                    if pane == .filters {
                                        Button("Clear", action: clearFilters)
                                            .buttonStyle(.glass)
                                            .buttonBorderShape(.capsule)
                                            .accessibilityLabel("Clear all filters")
                                    }
                                    DoneButton { showPane(nil) }
                                        .keyboardShortcut(.defaultAction)
                                }
                                .padding(.horizontal, 20)
                                .padding(.top, 16)
                                .padding(.bottom, 14)
                                .background(focusDismissalBackground)
                                .background(Ink.paper)
                                .overlay(alignment: .bottom) { Divider() }
                            }
                            .frame(width: filterPaneWidth)
                            .clipShape(.rect(cornerRadius: 22))
                            .background {
                                RoundedRectangle(cornerRadius: 22).fill(.clear)
                                    .glassEffect(.regular, in: .rect(cornerRadius: 22))
                            }
                            .padding([.top, .bottom, .trailing], filterPaneInset)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                .animation(reduceMotion ? nil : .smooth(duration: 0.28), value: pane != nil)
            }
            .clipped()
            .onChange(of: focusedField) { previous, _ in
                if previous == .transactionNotes { budget.endNoteEditing() }
            }
            .onDisappear {
                if focusedField == .transactionNotes { budget.endNoteEditing() }
            }
            .toolbar {
                if isSelected {
                    ToolbarItem(placement: .navigation) {
                        groupPicker
                    }
                }
            }
    }

    private func clearFilters() {
        focusedField = nil
        accountID = nil
        usesStartDate = false
        usesEndDate = false
        startDate = budget.defaultEntryDate
        endDate = budget.defaultEntryDate
        usesMinimum = false
        usesMaximum = false
        minimumAmount = ""
        maximumAmount = ""
        selectedCategories.removeAll()
        categoryQuery = ""
    }

    private func showPane(_ next: Pane?) {
        focusedField = nil
        budget.endNoteEditing()
        pane = next
    }

    private var groupPicker: some View {
        Picker("Group transactions by", selection: $grouping) {
            ForEach(Grouping.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .help("Group transactions by date, category, envelope, or account")
    }

    private func activityScrollView<Content: View>(@ViewBuilder content: @escaping (CGSize) -> Content) -> some View {
        GeometryReader { viewport in
            ScrollView {
                content(viewport.size)
                    .frame(maxWidth: .infinity, minHeight: viewport.size.height, alignment: .topLeading)
                    .background(focusDismissalBackground)
            }
        }
    }

    private var focusDismissalBackground: some View {
        Color.clear
            .contentShape(Rectangle())
            .onTapGesture { focusedField = nil }
            .accessibilityHidden(true)
    }

    private func activityList(sections transactionSections: [TransactionSection],
                              accountNames: [UUID: String]) -> some View {
        activityScrollView { viewport in
            let inset: CGFloat = isSelected && pane != nil ? 24 : 54
            let contentWidth = min(1_200, viewport.width)
            let tableWidth = max(0, contentWidth - inset * 2)
            VStack(alignment: .leading, spacing: 17) {
                HStack {
                    Eyebrow(label: month.title)
                    Spacer()
                    Button("Record Transfer", systemImage: "arrow.left.arrow.right") {
                        present(.transfer(nil, scopedAccountID: accountID))
                    }
                    .accessibilityIdentifier("record-transfer")
                }
                if let accountID {
                    HStack {
                        Label(accountNames[accountID, default: TransactionEntry.unknownAccount], systemImage: "building.columns")
                            .font(.headline)
                            .accessibilityIdentifier("activity-account-scope")
                        Spacer()
                        Button("Show all accounts") { self.accountID = nil }
                    }
                }
                ViewThatFits(in: .horizontal) {
                    HStack {
                        expandColumnsToggle
                        Spacer()
                        searchAndFilter
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        expandColumnsToggle
                        searchAndFilter
                    }
                }
                if transactionSections.isEmpty {
                    ContentUnavailableView("No matching transactions", systemImage: "magnifyingglass",
                                           description: Text(hasFilters ? "Adjust your filters or search." : "Try a merchant, income source, account, or category."))
                } else {
                    transactionTable(width: tableWidth, sections: transactionSections, accountNames: accountNames)
                        .frame(maxWidth: .infinity)
                }
            }.padding(.vertical, 33).padding(.horizontal, inset).frame(width: contentWidth)
                .frame(maxWidth: .infinity)
        }
    }

    private func transactionNotes(_ purchase: Purchase) -> some View {
        let id = purchase.id
        let notes = Binding(
            get: { purchase.notesText },
            set: { text in _ = budget.editNotes(text, for: id) }
        )
        return VStack(alignment: .leading, spacing: 8) {
            Text("Notes").font(.headline)
            TextField("Add a note", text: notes, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(3...8)
                .accessibilityLabel("Notes")
                .focused($focusedField, equals: .transactionNotes)
        }
        .padding(20)
        .id(id)
    }

    private func refundActions(for purchase: Purchase) -> some View {
        let refunds = budget.linkedRefunds(for: purchase.id)
        let refunded = refunds.reduce(0) { $0 + $1.cents }
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Refunds").font(.headline)
                Spacer()
                Button("Record Refund", systemImage: "arrow.uturn.backward") { present(.refund(purchase, nil)) }
                    .disabled(purchase.cents <= refunded)
                    .accessibilityIdentifier("record-refund")
            }
            ForEach(refunds) { refund in
                Button { present(.refund(purchase, refund)) } label: {
                    HStack {
                        Text(refund.date.formatted(.dateTime.month(.abbreviated).day().year()))
                        Spacer()
                        Text("+\(money(refund.cents))").monospacedDigit().foregroundStyle(Ink.forest)
                    }
                    .padding(.vertical, 5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(HoverRow())
                .accessibilityLabel("Edit \(money(refund.cents)) refund received \(refund.date.formatted(date: .abbreviated, time: .omitted))")
                .accessibilityIdentifier("linked-refund")
            }
        }
        .padding(20)
    }

    private var expandColumnsToggle: some View {
        Toggle("Expand Columns", isOn: $expandsColumns)
            .toggleStyle(.switch)
            .fixedSize()
    }

    private var searchAndFilter: some View {
        HStack {
            TextField("Find a transaction", text: $query)
                .textFieldStyle(.roundedBorder)
                .focused($focusedField, equals: .transactionSearch)
                .accessibilityLabel("Find a transaction")
                .frame(width: 170)
            Button { showPane(pane == .filters ? nil : .filters) } label: {
                Label("Filter", systemImage: hasFilters
                      ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease")
            }
            .accessibilityValue(hasFilters ? "Filters active" : "Off")
            .accessibilityHint(pane == .filters ? "Hide filter pane" : "Show filter pane")
        }
    }

    private func transactionTable(
        width: CGFloat, sections: [TransactionSection], accountNames: [UUID: String]
    ) -> some View {
        let sectionIndent: CGFloat = grouping == .recent ? 0 : 20
        let columnWidth = width - sectionIndent
        let showsDetails = expandsColumns && columnWidth >= 460
        let layout = ColumnLayout(width: columnWidth, expanded: showsDetails, shares: columnShares[showsDetails])
        return VStack(spacing: 0) {
            columns(layout: layout, showsDetails: showsDetails, showsChevron: false, category: "Category",
                    envelope: "Envelope", notes: "Notes", account: "Account") {
                sortHeader("Date", column: .date)
            } purchase: {
                sortHeader(showsDetails ? "Description" : "Transaction", column: .merchant)
            } amount: {
                sortHeader("Amount", column: .amount)
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Ink.muted)
            .padding(.vertical, 6)
            .overlay(alignment: .leading) {
                resizeHandles(layout, expanded: showsDetails)
            }
            .padding(.leading, sectionIndent)

            ForEach(sections) { section in
                if grouping != .recent {
                    DisclosureGroup(isExpanded: Binding(
                        get: { expandedSections[grouping, default: []].contains(section.id) },
                        set: { expanded in
                            if expanded { expandedSections[grouping, default: []].insert(section.id) }
                            else { expandedSections[grouping, default: []].remove(section.id) }
                        }
                    )) {
                        ForEach(section.entries, id: \.rowID) { item in
                            Rule()
                            transactionRow(item, accountNames: accountNames,
                                        layout: layout, width: columnWidth, showsDetails: showsDetails)
                        }
                    } label: {
                        sectionHeading(section)
                            .font(.headline)
                            .padding(.vertical, 9)
                            .contentShape(Rectangle())
                    }
                    .disclosureGroupStyle(SectionDisclosureStyle(indent: sectionIndent,
                                                                headerID: grouping == .account ? "activity-account-group-" + section.id : nil))
                } else {
                    ForEach(section.entries, id: \.rowID) { item in
                        Rule()
                        transactionRow(item, accountNames: accountNames,
                                    layout: layout, width: columnWidth, showsDetails: showsDetails)
                    }
                }
            }
        }
    }

    private func resizeHandles(_ layout: ColumnLayout, expanded: Bool) -> some View {
        ZStack(alignment: .leading) {
            ForEach(layout.fields.indices.dropLast(), id: \.self) { index in
                let preceding = layout.fields.prefix(index + 1)
                let edge = preceding.reduce(CGFloat(6)) { $0 + layout.widths[$1, default: 0] }
                    + layout.spacing * (CGFloat(index) + 0.5)
                Rectangle()
                    .fill(Ink.rule)
                    .frame(width: 1, height: 12)
                    .frame(width: 8, height: 24)
                    .contentShape(Rectangle())
                    .pointerStyle(.columnResize)
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                        .onChanged { value in
                            let start = dragStart ?? layout
                            dragStart = start
                            guard start.spare > 0, start.fields == layout.fields else { return }
                            let left = start.fields[index]
                            let right = start.fields[index + 1]
                            var extra = start.widths
                            for field in start.fields {
                                extra[field, default: 0] -= start.minimums[field, default: 0]
                            }
                            let shift = min(extra[right, default: 0], max(-extra[left, default: 0], value.translation.width))
                            extra[left, default: 0] += shift
                            extra[right, default: 0] -= shift
                            columnShares[expanded] = extra.mapValues { $0 / start.spare }
                        }
                        .onEnded { _ in dragStart = nil })
                    .offset(x: edge - 4)
            }
        }
        .accessibilityHidden(true)
    }

    private func sortHeader(_ title: String, column: SortColumn) -> some View {
        let isActive = sortColumn == column
        return Button {
            if isActive {
                sortOrder = sortOrder == .forward ? .reverse : .forward
            } else {
                sortColumn = column
                sortOrder = column.initialOrder
            }
        } label: {
            HStack(spacing: 4) {
                Text(title)
                if isActive {
                    Image(systemName: sortOrder == .forward ? "chevron.up" : "chevron.down")
                        .font(.caption2)
                        .accessibilityHidden(true)
                }
            }
            .foregroundStyle(isActive ? Ink.text : Ink.muted)
            .contentShape(Rectangle())
        }
        .buttonStyle(HoverRow())
        .accessibilityValue(isActive ? (sortOrder == .forward ? "Ascending" : "Descending") : "")
        .accessibilityHint(isActive ? "Reverse sort order" : "Sort by this column")
    }

    private func sectionHeading(_ section: TransactionSection) -> some View {
        let total = section.entries.reduce(Decimal.zero) { $0 + Decimal($1.signedCents) }
        return HStack {
            Text(section.title)
                .fontWeight(.bold)
            if grouping == .category {
                Image(systemName: SymbolCatalog.symbol(forCategory: section.title))
                    .foregroundStyle(Ink.muted)
                    .accessibilityHidden(true)
            } else if grouping == .account {
                let account = budget.accounts.first { $0.id == section.entries.first?.accountID }
                Image(systemName: account?.kind.symbolName ?? "building.columns")
                    .foregroundStyle(Ink.muted)
                    .accessibilityHidden(true)
            } else if let pocket = section.entries.first?.pocket {
                Image(systemName: pocket.symbol)
                    .foregroundStyle(pocket.group.tint)
                    .accessibilityHidden(true)
            }
            Spacer()
            Text(total > 0 ? "+" + money(total) : money(total))
                .font(.title3.bold())
                .monospacedDigit()
                .fixedSize()
                .foregroundStyle(Ink.text)
        }
    }

    private func activatingDate(_ date: Binding<Date>, enabled: Binding<Bool>) -> Binding<Date> {
        Binding(get: { date.wrappedValue }, set: { newDate in
            date.wrappedValue = newDate
            enabled.wrappedValue = true
        })
    }

    private func filterPane(inRange: [TransactionEntry], hasEntries: Bool) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker("Account", selection: $accountID) {
                Text("All accounts").tag(nil as UUID?)
                ForEach(budget.accounts) { account in
                    Text(account.name).tag(Optional(account.id))
                }
            }
            .pickerStyle(.menu)
            .controlHoverHighlight()
            .accessibilityIdentifier("transaction-account-filter")

            Divider()

            Text("Date").fontWeight(.medium)
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 12) {
                GridRow {
                    Text("From").accessibilityHidden(true)
                    Toggle("From", isOn: $usesStartDate)
                        .labelsHidden()
                    DatePicker("From", selection: activatingDate($startDate, enabled: $usesStartDate),
                               in: ...(usesEndDate ? endDate : Date.distantFuture),
                               displayedComponents: .date)
                        .focused($focusedField, equals: .startDate)
                        .labelsHidden()
                }
                GridRow {
                    Text("Through").accessibilityHidden(true)
                    Toggle("Through", isOn: $usesEndDate)
                        .labelsHidden()
                    DatePicker("Through", selection: activatingDate($endDate, enabled: $usesEndDate),
                               in: (usesStartDate ? startDate : Date.distantPast)...,
                               displayedComponents: .date)
                        .focused($focusedField, equals: .endDate)
                        .labelsHidden()
                }
            }
            .toggleStyle(.switch)

            Divider()

            Text("Amount").fontWeight(.medium)
                .help("Minimum and maximum use the amount before its sign.")
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 12) {
                GridRow {
                    Toggle("Minimum", isOn: $usesMinimum)
                    AmountBoundField(label: "Minimum amount in dollars", text: $minimumAmount, enabled: $usesMinimum,
                                     focus: $focusedField, field: .minimum)
                }
                GridRow {
                    Toggle("Maximum", isOn: $usesMaximum)
                    AmountBoundField(label: "Maximum amount in dollars", text: $maximumAmount, enabled: $usesMaximum,
                                     focus: $focusedField, field: .maximum)
                }
            }
            .toggleStyle(.switch)
            .textFieldStyle(.roundedBorder)
            if let amountMessage {
                Text(amountMessage).font(.caption).foregroundStyle(Ink.muted)
            }

            if hasEntries {
                Divider()
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        Text("Categories").fontWeight(.medium)
                        TextField("Search categories", text: $categoryQuery)
                            .textFieldStyle(.roundedBorder)
                            .focused($focusedField, equals: .categorySearch)
                            .accessibilityLabel("Search categories")
                    }
                    Button("Reset") { selectedCategories.removeAll() }
                        .buttonStyle(.glass)
                        .buttonBorderShape(.capsule)
                        .disabled(selectedCategories.isEmpty)
                        .opacity(selectedCategories.isEmpty ? 0 : 1)
                        .accessibilityHidden(selectedCategories.isEmpty)
                        .accessibilityLabel("Reset category filter")
                }
                categoryList(inRange)
            }
        }
        .datePickerStyle(.field)
        .onChange(of: startDate) { _, start in
            if !usesEndDate { endDate = max(start, endDate) }
        }
        .onChange(of: endDate) { _, end in
            if !usesStartDate { startDate = min(startDate, end) }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func categoryList(_ inRange: [TransactionEntry]) -> some View {
        let categories = Set(inRange.map(\.category)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        let search = categoryQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = categories.filter { search.isEmpty || $0.localizedCaseInsensitiveContains(search) }
        return VStack(spacing: 6) {
            if matches.isEmpty {
                Text("No matching categories").foregroundStyle(.secondary)
            }
            ForEach(matches, id: \.self) { category in
                let selected = selectedCategories.contains(category)
                Button {
                    withAnimation(reduceMotion ? nil : .smooth(duration: 0.18)) {
                        if selected {
                            selectedCategories.remove(category)
                        } else {
                            selectedCategories.insert(category)
                        }
                    }
                } label: {
                    HStack {
                        Text(category)
                        Spacer()
                        if selected {
                            Image(systemName: "checkmark")
                                .fontWeight(.semibold)
                                .transition(.asymmetric(insertion: .scale.combined(with: .opacity), removal: .opacity))
                                .accessibilityHidden(true)
                        }
                    }
                    .padding(.horizontal, 8)
                    .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                    .contentShape(Capsule())
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.capsule)
                .tint(selected ? Ink.active : nil)
                .overlay {
                    Capsule()
                        .strokeBorder(Ink.forest.opacity(hoveredCategory == category ? 0.65 : 0), lineWidth: 1.5)
                        .allowsHitTesting(false)
                }
                .onHover { inside in
                    if inside { hoveredCategory = category }
                    else if hoveredCategory == category { hoveredCategory = nil }
                }
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    private func transactionRow(
        _ item: TransactionEntry, accountNames: [UUID: String], layout: ColumnLayout, width: CGFloat, showsDetails: Bool
    ) -> some View {
        let date = item.date.formatted(.dateTime.month(.abbreviated).day())
        let account = item.accountLabel(accountNames: accountNames)
        let subtitle = item.subtitle(accountNames: accountNames)
        let details = item.isTransfer && account == subtitle ? subtitle : "\(subtitle), account \(account)"
        let iconPocket = item.isTransfer ? nil : item.pocket

        let selected = pane == .transaction(item.id)
        return Button {
            switch item.record {
            case .purchase:
                showPane(.transaction(item.id))
            case let .deposit(receipt):
                showPane(nil)
                present(.income(receipt.pocket, receipt))
            case let .refund(refund):
                if let purchase = budget.originalPurchase(for: refund) {
                    showPane(nil)
                    present(.refund(purchase, refund))
                }
            case let .transfer(transfer, _):
                showPane(nil)
                present(.transfer(transfer))
            }
        } label: {
            columns(layout: layout, showsDetails: showsDetails, category: item.category,
                    envelope: item.envelopeTitle, notes: item.notesText, account: account) {
                Text(date).font(.caption).foregroundStyle(Ink.muted)
            } purchase: {
                HStack(spacing: 8) {
                    if width >= 340 {
                        Image(systemName: iconPocket?.symbol ?? "arrow.left.arrow.right")
                            .foregroundStyle(iconPocket?.group.tint ?? Ink.muted)
                            .frame(width: 22)
                            .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.displayTitle).font(.system(size: 13, weight: .medium))
                        if !showsDetails || item.isTransfer {
                            Text(subtitle)
                                .font(.caption).foregroundStyle(Ink.muted)
                                .lineLimit(item.isTransfer ? 2 : 1)
                                .help(item.isTransfer ? subtitle : "")
                        }
                    }
                    .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } amount: {
                Text(item.amount)
                    .monospacedDigit()
                    .foregroundStyle(item.isCredit ? Ink.forest : Ink.text)
            }
            .padding(.vertical, 4)
            .frame(minHeight: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(HoverRow())
        .background(selected ? Ink.active : .clear, in: .rect(cornerRadius: 8))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityLabel("View \(item.displayTitle), \(details), \(item.accessibleAmount), \(date)")
        .accessibilityValue(item.notesText)
        .accessibilityIdentifier(item.isTransfer ? "transaction-transfer" : (item.isCredit ? "transaction-credit" : "transaction-debit"))
    }

    private func columns<DateCell: View, PurchaseCell: View, AmountCell: View>(
        layout: ColumnLayout,
        showsDetails: Bool,
        showsChevron: Bool = true,
        category: String,
        envelope: String,
        notes: String,
        account: String,
        @ViewBuilder date: () -> DateCell,
        @ViewBuilder purchase: () -> PurchaseCell,
        @ViewBuilder amount: () -> AmountCell
    ) -> some View {
        let notesWidth = layout.widths[.notes, default: 0]
        return HStack(spacing: layout.spacing) {
            date().lineLimit(1).frame(width: layout.widths[.date], alignment: .leading)
            purchase()
                .frame(width: layout.widths[.merchant], alignment: .leading)
            if showsDetails {
                Group {
                    if showsChevron { Text(category) }
                    else { sortHeader(category, column: .category) }
                }
                .lineLimit(1)
                .frame(width: layout.widths[.category], alignment: .leading)
                Group {
                    if showsChevron { Text(envelope) }
                    else { sortHeader(envelope, column: .envelope) }
                }
                .lineLimit(1)
                .frame(width: layout.widths[.envelope], alignment: .leading)
            }
            Group {
                if showsChevron {
                    ActivityNotePreview(notes: notes, query: query, width: notesWidth)
                        .help(notes)
                } else {
                    sortHeader(notes, column: .notes)
                }
            }
            .lineLimit(1)
            .frame(width: notesWidth, alignment: .leading)
            Group {
                if showsChevron {
                    Text(account).font(.caption).help(account)
                } else {
                    sortHeader(account, column: .account)
                }
            }
            .lineLimit(1)
            .frame(width: layout.widths[.account], alignment: .leading)
            amount()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(width: layout.widths[.amount], alignment: .trailing)
            Image(systemName: "chevron.right")
                .font(.caption2)
                .foregroundStyle(Ink.muted)
                .frame(width: 10)
                .opacity(showsChevron ? 1 : 0)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 6)
    }

}

private struct MonthlySpendingChart: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let purchase: Purchase
    let entries: [TransactionEntry]
    let fundingPlan: Int

    private struct Total: Identifiable, Equatable {
        let label: String
        let name: String
        let cents: Int
        var planned: Int? = nil
        var id: String { label }
    }

    private var totals: [Total] {
        var merchant = 0, category = 0, funding = 0
        for item in entries where item.affectsSpending {
            let spending = -item.signedCents
            if item.title.localizedCaseInsensitiveCompare(purchase.merchant) == .orderedSame { merchant += spending }
            if item.category == purchase.category { category += spending }
            if item.pocket == purchase.pocket { funding += spending }
        }
        return [
            Total(label: "Merchant", name: purchase.merchant, cents: merchant),
            Total(label: "Category", name: purchase.category, cents: category),
            Total(label: "Funding From", name: purchase.pocket.title, cents: funding, planned: fundingPlan)
        ]
    }

    var body: some View {
        let rows = totals
        let animation: Animation? = reduceMotion ? nil : .smooth(duration: 0.3)
        let maximum = max(rows.map(\.cents).max() ?? 0, 1)
        let minimum = min(rows.map(\.cents).min() ?? 0, 0)
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Monthly spending").font(.headline)
                Text(purchase.date.formatted(.dateTime.month(.wide).year()))
                    .font(.caption).foregroundStyle(Ink.muted)
            }
            ForEach(rows) { row in
                let covered = min(row.cents, row.planned ?? row.cents)
                let excess = row.cents - covered
                VStack(alignment: .leading, spacing: 4) {
                    Text(row.label).font(.caption).foregroundStyle(Ink.muted)
                    HStack(alignment: .firstTextBaseline) {
                        Text(row.name)
                            .contentTransition(.opacity)
                            .animation(animation, value: row.name)
                        Spacer()
                        Text(money(row.cents)).monospacedDigit().fixedSize()
                    }
                    Chart {
                        BarMark(xStart: .value("Start", min(0, covered)), xEnd: .value("Spent", max(0, covered)),
                                y: .value("Group", row.label))
                            .foregroundStyle(Ink.forest)
                        if row.planned != nil {
                            BarMark(xStart: .value("Budget", covered), xEnd: .value("Spent", row.cents),
                                    y: .value("Group", row.label))
                                .foregroundStyle(.red)
                        }
                    }
                    .chartXScale(domain: minimum...maximum)
                    .chartXAxis(.hidden)
                    .chartYAxis(.hidden)
                    .frame(height: 10)
                    .clipShape(.rect(cornerRadius: 3))
                    .accessibilityHidden(true)
                    .animation(animation, value: rows)
                    if excess > 0 {
                        Text("\(money(excess)) over budget")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.red)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

private struct AmountBoundField: View {
    let label: String
    @Binding var text: String
    @Binding var enabled: Bool
    let focus: FocusState<ActivityField?>.Binding
    let field: ActivityField
    @State private var edited = false

    var body: some View {
        TextField("$0.00", text: Binding(get: { text }, set: { value in
            text = value
            edited = true
        }))
        .accessibilityLabel(label)
        .focused(focus, equals: field)
        .onSubmit(commit)
        .onChange(of: focus.wrappedValue == field) { _, focused in
            if !focused { commit() }
        }
        .onChange(of: enabled) { _, _ in edited = false }
        .onDisappear(perform: commit)
    }

    private func commit() {
        guard edited else { return }
        edited = false
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            enabled = false
        } else if parseCents(text) != nil {
            enabled = true
        }
    }
}
