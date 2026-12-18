import SwiftUI

enum Page: Hashable {
    case home, plan, accounts, activity, trends

    /// Home opens first. UI tests of the other pages pass `-TritonStartPage plan`.
    static var initial: Page {
        #if TRITON_DEV
        UserDefaults.standard.string(forKey: "TritonStartPage") == "plan" ? .plan : .home
        #else
        .home
        #endif
    }
}

struct TritonRootView: View {
    let budget: Budget
    @State private var selectedPage: Page

    init(budget: Budget, startPage: Page = .initial) {
        self.budget = budget
        _selectedPage = State(initialValue: startPage)
    }

    private enum PlanMode: Hashable {
        case envelopes, cashFlow
    }

    @State private var planMode = PlanMode.envelopes
    @State private var disclosures = PlanDisclosures()
    @State private var activityAccountID: UUID?
    @State private var activityHistoryID = UUID()
    @State private var activityPurchaseID: UUID?
    private enum PlanDetail {
        case group(BudgetGroup)
        case pocket(Pocket)

    }

    @Environment(\.scenePhase) private var scenePhase
    @State private var calendarError: String?

    @State private var detail: PlanDetail?
    @State private var pendingPocket: Pocket?
    private var selection: Pocket? {
        if case .pocket(let pocket) = detail { return pocket }
        return nil
    }

    @FocusState private var focusedPocket: Pocket?
    @State private var sheet: PlanSheet?
    @AppStorage("Budget.Appearance") private var appearance = "system"
    @AppStorage("Budget.TabCustomization") private var tabCustomization: TabViewCustomization
    @AppStorage("Budget.EnvelopeOrder") private var savedEnvelopeOrder = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var scheme: ColorScheme? {
        switch appearance {
        case "light": .light
        case "dark": .dark
        default: nil
        }
    }

    var body: some View {
        TabView(selection: Binding(get: { selectedPage }, set: selectPage)) {
            Tab("Home", systemImage: "house", value: Page.home) {
                HomeView(budget: budget, open: openFromHome)
            }
            .customizationID("com.brendonstanley.Triton.tabs.home")
            .accessibilityIdentifier("home-nav")
            Tab("Plan", systemImage: "calendar", value: Page.plan) {
                PlanMonthPager(budget: budget) { month in
                    planContent(month: month)
                }
            }
            .customizationID("com.brendonstanley.Triton.tabs.plan")
            .accessibilityIdentifier("plan-nav")
            Tab("Accounts", systemImage: "building.columns", value: Page.accounts) {
                AccountsView(budget: budget) { account in
                    activityAccountID = account.id
                    activityHistoryID = UUID()
                    selectPage(.activity)
                }
            }
            .customizationID("com.brendonstanley.Triton.tabs.accounts")
            .accessibilityIdentifier("accounts-nav")
            Tab("Transactions", systemImage: "list.bullet", value: Page.activity) {
                PlanMonthPager(budget: budget, months: budget.transactionMonths,
                               accessibilityID: "transactions-month-pager") { month in
                    let isSelected = month.periodKey == budget.month.periodKey
                    ActivityView(budget: budget, month: month, isSelected: isSelected, accountID: $activityAccountID,
                                 initialPurchaseID: isSelected && activityAccountID == nil ? activityPurchaseID : nil) {
                        sheet = $0
                    }
                    .id(activityHistoryID)
                }
            }
            .customizationID("com.brendonstanley.Triton.tabs.activity")
            .accessibilityIdentifier("activity-nav")
            Tab("Trends", systemImage: "chart.line.uptrend.xyaxis", value: Page.trends) {
                Color.clear
            }
            .customizationID("com.brendonstanley.Triton.tabs.trends")
            .accessibilityIdentifier("trends-nav")
        }
        .tabViewStyle(.sidebarAdaptable)
        .tabViewCustomization($tabCustomization)
        .toolbar { toolbarItems }
        // The blank window title stretches to push the toolbar controls to the trailing edge, but
        // it keeps a minimum width that the Transactions controls need, so that page drops it.
        .toolbar(removing: selectedPage == .activity ? .title : nil)
        .frame(minWidth: 780, minHeight: 535)
        .background {
            if reduceTransparency {
                Ink.paper.ignoresSafeArea()
            } else {
                Rectangle().fill(.clear)
                    .glassEffect(.regular, in: Rectangle())
                    .overlay(Ink.paper.opacity(0.67))
                    .ignoresSafeArea()
            }
        }
        .containerBackground(.clear, for: .window)
        .foregroundStyle(Ink.text)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .sheet(item: $sheet) { item in
            switch item {
            case let .account(account):
                AccountEditor(budget: budget, original: account) { sheet = nil }
                    .frame(width: 420)
            case let .purchase(purchase, pocket):
                PurchaseEditor(budget: budget, original: purchase, suggestedPocket: pocket)
            case let .refund(purchase, refund):
                RefundEditor(budget: budget, purchase: purchase, original: refund, showPurchase: showPurchase)
            case let .transfer(transfer, scopedAccountID):
                TransferEditor(budget: budget, original: transfer, scopedAccountID: scopedAccountID)
            case let .planning(pocket):
                if pocket.group == .income {
                    IncomeEditor(budget: budget, source: pocket, edit: .expectation)
                } else {
                    PlanEditor(budget: budget, pocket: pocket, mode: .plan)
                }
            case let .income(pocket, receipt):
                IncomeEditor(budget: budget, source: pocket, edit: .deposit(receipt))
            case let .contribution(pocket):
                PlanEditor(budget: budget, pocket: pocket, mode: .save)
            case let .monthReview(month):
                MonthReviewView(budget: budget, month: month)
            case let .envelopeRule(pocket):
                EnvelopeRuleEditor(budget: budget, pocket: pocket)
            case .planRules:
                PlanRulesEditor(budget: budget)
            case let .envelope(group, pocket):
                EnvelopeEditor(budget: budget, group: group, original: pocket) { saved in
                    if pocket == nil, let saved {
                        disclosures[budget.month.periodKey].expanded.insert(group)
                        select(saved)
                    } else if let saved, saved.isArchived, !budget.month.hasActivity(saved) {
                        select(nil)
                    }
                }
            }
        }
        .preferredColorScheme(scheme)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refreshCalendar() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in refreshCalendar() }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in refreshCalendar() }
        .alert("Couldn’t update the planning horizon", isPresented: Binding(
            get: { calendarError != nil }, set: { if !$0 { calendarError = nil } }
        )) { Button("OK") {} } message: { Text(calendarError ?? "") }
        .onChange(of: budget.month.periodKey) {
            detail = pendingPocket.map(PlanDetail.pocket)
            pendingPocket = nil
            sheet = nil
            if let activityPurchaseID, budget.purchase(withID: activityPurchaseID) == nil {
                self.activityPurchaseID = nil
            }
        }
    }

    private func showPurchase(_ purchase: Purchase) {
        sheet = nil
        budget.selectMonth(purchase.date)
        activityAccountID = nil
        activityPurchaseID = purchase.id
        activityHistoryID = UUID()
        selectPage(.activity)
    }

    private func openFromHome(_ destination: HomeDestination) {
        switch destination {
        case .transactions:
            budget.selectMonth(budget.currentMonth.periodKey)
            activityAccountID = nil
            activityHistoryID = UUID()
            selectPage(.activity)
        case .cashFlow:
            budget.selectMonth(budget.currentMonth.periodKey)
            planMode = .cashFlow
            selectPage(.plan)
        case let .plan(period, pocket):
            planMode = .envelopes
            if let pocket { disclosures[period].expanded.insert(pocket.group) }
            if period == budget.month.periodKey {
                detail = pocket.map(PlanDetail.pocket)
            } else {
                // Changing the month clears the inspector, so the envelope opens after the change.
                pendingPocket = pocket
                budget.selectMonth(period)
            }
            selectPage(.plan)
        }
    }

    private func selectPage(_ page: Page) {
        if page == .activity, budget.isPlanning(budget.monthStart), let latest = budget.transactionMonths.last {
            budget.selectMonth(latest.periodKey)
        }
        selectedPage = page
    }

    private func refreshCalendar() {
        do {
            try budget.refreshCalendar()
            selectPage(selectedPage)
        } catch {
            calendarError = error.localizedDescription
        }
    }

    private var orderedEnvelopes: [Pocket] {
        let saved = savedEnvelopeOrder.split(separator: ",").compactMap { budget.envelope(withID: String($0)) }
        var seen = Set<Pocket>()
        return (saved + budget.envelopes).filter { seen.insert($0).inserted }
    }

    private func saveEnvelopeOrder(_ pockets: [Pocket]) {
        let reordered = Set(pockets)
        savedEnvelopeOrder = (orderedEnvelopes.filter { !reordered.contains($0) } + pockets)
            .map(\.rawValue).joined(separator: ",")
    }

    @ViewBuilder
    private func planContent(month: BudgetMonth) -> some View {
        if planMode == .cashFlow {
            CashFlowView(budget: budget, month: month) { sheet = $0 }
        } else {
            envelopePlan(month: month)
        }
    }

    private func envelopePlan(month: BudgetMonth) -> some View {
        GeometryReader { geometry in
            let disclosure = disclosures[month.periodKey]
            let inspectorWidth = min(348, max(294, geometry.size.width * 0.31))
            let isSelectedMonth = month.periodKey == budget.month.periodKey
            let showsInspector = isSelectedMonth && detail != nil
            MonthlyPlan(month: month, isPlanning: budget.isPlanning(month.start),
                            rollover: budget.rolloverStatus(for: month, includingTentative: isSelectedMonth),
                            orderedEnvelopes: orderedEnvelopes, saveEnvelopeOrder: saveEnvelopeOrder,
                            expanded: disclosure.expanded, selection: isSelectedMonth ? selection : nil,
                            focusedPocket: isSelectedMonth ? $focusedPocket : nil,
                            open: { select($0) },
                            openReview: budget.isFinished(month) ? { sheet = .monthReview(month) } : nil,
                            setExpanded: { setExpanded($0, $1, disclosure: disclosure) })
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.trailing, showsInspector ? inspectorWidth + 12 : 0)
                .overlay(alignment: .trailing) {
                    ZStack(alignment: .trailing) {
                        if showsInspector, let detail {
                            Group {
                                switch detail {
                                case .pocket(let pocket):
                                    EnvelopeInspector(budget: budget, pocket: pocket,
                                                      close: { select(nil) }, present: { sheet = $0 })
                                case .group(let group):
                                    BudgetGroupInspector(budget: budget, group: group,
                                                         pockets: month.visibleEnvelopes(orderedEnvelopes.filter { $0.group == group }),
                                                         close: { select(nil) },
                                                         create: { sheet = .envelope(group, nil) }) { pocket in
                                        disclosure.expanded.insert(group)
                                        select(pocket)
                                    }
                                }
                            }
                                .frame(width: inspectorWidth)
                                .background {
                                    RoundedRectangle(cornerRadius: 22).fill(.clear)
                                        .glassEffect(.regular, in: .rect(cornerRadius: 22))
                                }
                                .padding([.top, .bottom, .trailing], 12)
                                .transition(.move(edge: .trailing).combined(with: .opacity))
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: showsInspector)
                }
                .clipped()
        }
    }

    @ToolbarContentBuilder
    private var toolbarItems: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            HStack(spacing: 8) {
                Image("TritonMark").resizable().frame(width: 26, height: 26)
                    .accessibilityHidden(true)
                Text(HouseholdStore.title).font(serif(23))
            }
        }.sharedBackgroundVisibility(.hidden)
        ToolbarSpacer(.flexible)
        if selectedPage == .activity {
            ToolbarItem {
                Button {
                    sheet = .purchase(nil, nil)
                } label: {
                    Label("Add purchase", systemImage: "plus").font(.system(size: 12.5, weight: .medium))
                }
                .labelStyle(.titleAndIcon)
                .keyboardShortcut("n", modifiers: .command)
                .accessibilityIdentifier("new-purchase")
            }.visibilityPriority(.high)
        }
        if selectedPage == .plan {
            ToolbarItem {
                Picker("Plan view", selection: $planMode) {
                    Text("Envelopes").tag(PlanMode.envelopes)
                    Text("Cash flow").tag(PlanMode.cashFlow)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityLabel("Plan view")
                .accessibilityIdentifier("plan-mode")
                .help("Switch between envelopes and the month’s cash flow")
            }
        }
        if selectedPage == .accounts {
            ToolbarItem {
                Button("Add account", systemImage: "plus") { sheet = .account(nil) }
                    .labelStyle(.titleAndIcon)
                    .accessibilityIdentifier("new-account")
            }
        }
        let months = selectedPage == .activity ? budget.transactionMonths : budget.months
        if budget.months.count > 1, selectedPage != .home {
            ToolbarItem {
                Picker("Budget year", selection: Binding(get: { budget.year },
                                                         set: { budget.selectYear($0, among: months) })) {
                    ForEach(budget.years(in: months), id: \.self) { year in
                        Text(year.formatted(.number.grouping(.never))).tag(year)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .controlHoverHighlight()
                .accessibilityLabel("Budget year")
                .accessibilityIdentifier("budget-year")
            }.visibilityPriority(.high)
            ToolbarItem {
                Picker("Budget month", selection: Binding(get: { budget.month.periodKey }, set: selectToolbarMonth)) {
                    ForEach(budget.periods(in: budget.year, among: months), id: \.self) { start in
                        Text(start.formatted(.dateTime.month(.wide))).tag(start)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .controlHoverHighlight()
                .accessibilityLabel("Budget month")
                .accessibilityIdentifier("budget-month")
            }.visibilityPriority(.high)
        }
        // Undo and Redo may overflow first: the Edit menu and ⌘Z / ⇧⌘Z still reach them.
        transactionHistoryButtons
        ToolbarItem {
            Menu {
                Picker("Appearance", selection: $appearance) {
                    Text("System").tag("system")
                    Text("Light").tag("light")
                    Text("Dark").tag("dark")
                }
                Menu("Plan colors") {
                    ForEach(BudgetGroup.allCases) { group in
                        Text("\(group.title) · \(group.colorName)")
                    }
                }
            } label: {
                Label("More", systemImage: "ellipsis")
            }
            .controlHoverHighlight()
            .help("More options")
        }.visibilityPriority(.high)
    }

    private func selectToolbarMonth(_ start: Date) {
        let animation: Animation? = selectedPage == .plan && !reduceMotion ? .easeInOut(duration: 0.28) : nil
        withAnimation(animation) { budget.selectMonth(start) }
    }

    private var transactionHistoryButtons: some ToolbarContent {
        ToolbarItemGroup {
            Button("Undo", systemImage: "arrow.uturn.backward", action: budget.undoTransaction)
                .disabled(!budget.canUndoTransaction)
                .help("Undo")
            Button("Redo", systemImage: "arrow.uturn.forward", action: budget.redoTransaction)
                .disabled(!budget.canRedoTransaction)
                .help("Redo")
        }
    }

    private func setExpanded(_ group: BudgetGroup, _ isExpanded: Bool, disclosure: PlanDisclosures.Month) {
        if isExpanded {
            disclosure.expanded.insert(group)
            detail = .group(group)
        } else {
            disclosure.expanded.remove(group)
            detail = nil
        }
    }

    private func select(_ pocket: Pocket?) {
        let previous = selection
        detail = pocket.map(PlanDetail.pocket)
        if pocket == nil { focusedPocket = previous }
    }
}

@MainActor
private final class PlanDisclosures {
    @Observable
    final class Month {
        var expanded: Set<BudgetGroup> = []
    }

    private var months: [Date: Month] = [:]

    subscript(period: Date) -> Month {
        if let disclosure = months[period] { return disclosure }
        let disclosure = Month()
        months[period] = disclosure
        return disclosure
    }
}

#if DEBUG
// A blank preview name keeps Xcode’s fallback title out of the toolbar.
#Preview(" ") {
    @Previewable @State var budget = Budget.inMemory(sampleHousehold: true)

    TritonRootView(budget: budget)
        .frame(width: 1040, height: 690)
}
#endif
