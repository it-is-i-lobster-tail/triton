import Foundation
import Observation
import SwiftData

@Observable @MainActor
final class Budget {
    let container: ModelContainer
    private let context: ModelContext
    private(set) var month: BudgetMonth
    private(set) var months: [BudgetMonth]
    private var currentPeriod: Date
    private let today: () -> Date
    private var budgetCalendar: Calendar
    @ObservationIgnored private var cachedPurchases: [Purchase]?
    @ObservationIgnored private var categorySnapshot: (date: Date, rows: [Purchase])?
    @ObservationIgnored private var inspectedPurchases: (pocket: Pocket, rows: [Purchase])?
    @ObservationIgnored private var continuousNoteID: UUID?
    private var refundRevision = 0
    private var transferRevision = 0
    private(set) var accounts: [BankAccount]
    /// Every envelope and income source in this store, archived ones included, in creation order.
    private(set) var envelopes: [Pocket]
    @ObservationIgnored private var transactionHistories: [Date: UndoManager] = [:]
    private var transactionHistory: UndoManager {
        if let existing = transactionHistories[month.periodKey] { return existing }
        let history = UndoManager()
        history.groupsByEvent = false
        transactionHistories[month.periodKey] = history
        return history
    }
    private(set) var canUndoTransaction = false
    private(set) var canRedoTransaction = false
    /// Bumped whenever a planning rule changes, so views that read the cash flow plan refresh.
    var planningRevision = 0

    // Previews and tests use the same schema with a disposable store.
    static func inMemory(sampleHousehold: Bool = false) -> Budget {
        try! Budget(container: TritonSchema.container(inMemory: true), legacyDefaults: nil,
                    sampleHousehold: sampleHousehold, referenceDate: sampleDate)
    }

    enum Seed {
        case personal
        case sampleHousehold
        case fixture(UserDefaults?)
    }

    convenience init(container: ModelContainer, legacyDefaults: UserDefaults?, sampleHousehold: Bool = false,
                     referenceDate: Date? = nil, clock: @escaping () -> Date = { .now }) throws {
        try self.init(container: container, seed: sampleHousehold ? .sampleHousehold : .fixture(legacyDefaults),
                      referenceDate: referenceDate, clock: clock)
    }

    init(container: ModelContainer, seed: Seed, referenceDate: Date? = nil, clock: @escaping () -> Date = { .now }) throws {
        self.container = container
        let context = container.mainContext
        self.context = context
        context.autosaveEnabled = false
        let calendar = Calendar(identifier: .gregorian)
        budgetCalendar = calendar
        let today = referenceDate.map { date in { date } } ?? clock
        self.today = today
        let current = BudgetPeriod.key(for: today(), calendar: calendar)
        currentPeriod = current
        let definitions = try Self.loadEnvelopeDefinitions(in: context)
        EnvelopeRegistry.shared.register(definitions)
        let pockets = definitions.map { Pocket.stored($0.id) }
        let existing = try context.fetch(FetchDescriptor<BudgetMonth>())
        let storedMonths: [BudgetMonth]
        if !existing.isEmpty {
            storedMonths = existing
        } else {
            switch seed {
            case .personal:
                let empty = LegacyPlan(accounts: [.manual], purchases: [], receipts: [], monthlyPlans: [:],
                                       savings: [:], available: 0)
                storedMonths = try Self.importPlans([(current, empty)], into: context)
            case .sampleHousehold:
                storedMonths = try Self.importPlans(Self.sampleHouseholdPlans, transfers: Self.sampleHouseholdTransfers,
                                                    into: context)
            case .fixture(let legacyDefaults):
                let data = legacyDefaults?.data(forKey: "novemberSampleBudget.v1")
                let source = try data.map { try JSONDecoder().decode(LegacyPlan.self, from: $0) } ?? Self.samplePlan
                storedMonths = try Self.importPlans([(Self.monthInterval.start, source)], into: context)
            }
        }
        let prepared = try BudgetPeriods.prepare(storedMonths, current: current, envelopes: pockets, in: context)
        envelopes = pockets
        months = prepared
        month = prepared.first { $0.periodKey == current }!
        if case .personal = seed {
            accounts = try context.fetch(FetchDescriptor<BankAccount>(sortBy: [SortDescriptor(\.name)]))
        } else {
            accounts = try Self.loadSampleAccounts(in: context)
        }
    }

    func refreshCalendar() throws {
        let calendar = Calendar(identifier: .gregorian)
        let current = BudgetPeriod.key(for: today(), calendar: calendar)
        if budgetCalendar != calendar { budgetCalendar = calendar }
        guard current != currentPeriod else { return }
        let existing = try context.fetch(FetchDescriptor<BudgetMonth>())
        let prepared = try BudgetPeriods.prepare(existing, current: current, envelopes: envelopes, in: context)
        months = prepared
        currentPeriod = current
        if !prepared.contains(where: { $0.periodKey == month.periodKey }) {
            selectMonth(current)
        }
    }

    /// Adds any missing built-in envelopes, so stores from before custom envelopes keep their names.
    private static func loadEnvelopeDefinitions(in context: ModelContext) throws -> [Pocket.Definition] {
        let rows = try context.fetch(FetchDescriptor<EnvelopeDefinition>())
        let ids = Set(rows.map(\.id))
        var definitions = rows.map(\.definition)
        let missing = Pocket.builtInDefinitions.filter { !ids.contains($0.id) }
        if !missing.isEmpty {
            for definition in missing {
                context.insert(EnvelopeDefinition(definition))
                definitions.append(definition)
            }
            do { try context.save() } catch {
                context.rollback()
                throw error
            }
        }
        return definitions.sorted { ($0.sortIndex, $0.id) < ($1.sortIndex, $1.id) }
    }

    private static func loadSampleAccounts(in context: ModelContext) throws -> [BankAccount] {
        var accounts = try context.fetch(FetchDescriptor<BankAccount>())
        let ids = Set(accounts.map(\.id))
        let starterAccounts = LegacyAccount.rosieAdditionalAccounts
        let missing = starterAccounts.filter { !ids.contains($0.id) }
        if !missing.isEmpty {
            // Rename the original account in place on upgrade to preserve its transactions.
            if missing.count == starterAccounts.count,
               let checking = accounts.first(where: { $0.id == BankAccount.manualID }) {
                let starter = LegacyAccount.rosieChecking
                checking.name = starter.name
                checking.institution = starter.institution
                checking.kind = starter.kind
            }
            for item in missing {
                let account = BankAccount(id: item.id, name: item.name, institution: item.institution, kind: item.kind)
                context.insert(account)
                accounts.append(account)
            }
            do { try context.save() } catch {
                context.rollback()
                throw error
            }
        }
        return accounts.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func importPlans(_ plans: [(start: Date, plan: LegacyPlan)], transfers: [AccountTransfer] = [],
                                    into context: ModelContext) throws -> [BudgetMonth] {
        var accounts: [UUID: BankAccount] = [:]
        do {
            for item in plans[0].plan.accounts {
                guard accounts[item.id] == nil else { throw CocoaError(.coderInvalidValue) }
                let account = BankAccount(id: item.id, name: item.name, institution: item.institution, kind: item.kind)
                context.insert(account)
                accounts[item.id] = account
            }
            var ids = Set<UUID>()
            let months = try plans.map { start, source in
                let month = BudgetMonth(start: start, available: source.available)
                context.insert(month)
                try importEnvelopes(source, into: context, month: month, accounts: accounts, ids: &ids)
                month.envelopeSet = BudgetMonth.envelopeSet(for: Pocket.builtIns)
                return month
            }
            for transfer in transfers {
                guard accounts[transfer.fromAccountID] != nil, accounts[transfer.toAccountID] != nil else {
                    throw CocoaError(.coderInvalidValue)
                }
                context.insert(BankTransfer(transfer))
            }
            try context.save()
            return months
        } catch {
            context.rollback()
            throw error
        }
    }

    private static func importEnvelopes(_ source: LegacyPlan, into context: ModelContext, month: BudgetMonth,
                                        accounts: [UUID: BankAccount], ids: inout Set<UUID>) throws {
        var envelopes: [Pocket: EnvelopePlan] = [:]
        for pocket in Pocket.builtIns {
            let saving = source.savings[pocket]
            let row = EnvelopePlan(pocket: pocket, planned: source.monthlyPlans[pocket] ?? 0,
                                   openingBalance: saving?.openingBalance ?? 0, contributed: saving?.contributed ?? 0,
                                   month: month)
            context.insert(row)
            envelopes[pocket] = row
        }
        for item in source.purchases {
            guard let account = accounts[item.accountID], let envelope = envelopes[item.pocket],
                  ids.insert(item.id).inserted else { throw CocoaError(.coderInvalidValue) }
            context.insert(BankTransaction(id: item.id, account: account, envelope: envelope, date: item.date,
                                           cents: item.cents, merchant: item.merchant, category: item.category, notes: item.notes))
        }
        for item in source.receipts {
            guard let account = accounts[item.accountID], let envelope = envelopes[item.pocket],
                  ids.insert(item.id).inserted else { throw CocoaError(.coderInvalidValue) }
            context.insert(BankTransaction(id: item.id, account: account, envelope: envelope, date: item.date, cents: item.cents))
        }
    }

    private func envelope(_ pocket: Pocket) -> EnvelopePlan? {
        month.envelope(pocket)
    }

    static var sampleDate: Date { november(21) }

    static var monthInterval: DateInterval {
        Calendar(identifier: .gregorian).dateInterval(of: .month, for: sampleDate)!
    }

    var monthStarts: [Date] { months.map(\.start) }
    var transactionMonths: [BudgetMonth] { months.filter { $0.periodKey <= currentPeriod } }
    var monthStart: Date { activeMonthInterval.start }
    var monthTitle: String { month.title }
    var year: Int { BudgetPeriod.utc.component(.year, from: month.periodKey) }
    var years: [Int] {
        years(in: months)
    }
    func years(in months: [BudgetMonth]) -> [Int] {
        Set(months.map { BudgetPeriod.utc.component(.year, from: $0.periodKey) }).sorted(by: >)
    }
    var periodsInSelectedYear: [Date] {
        periods(in: year, among: months)
    }
    func periods(in year: Int, among months: [BudgetMonth]) -> [Date] {
        months.map(\.periodKey).filter { BudgetPeriod.utc.component(.year, from: $0) == year }
    }
    var monthsInSelectedYear: [Date] {
        periodsInSelectedYear.map { budgetCalendar.dateInterval(of: .month, for: $0)!.start }
    }
    func isPlanning(_ date: Date) -> Bool { BudgetPeriod.key(for: date, calendar: budgetCalendar) > currentPeriod }
    func isFinished(_ month: BudgetMonth) -> Bool { month.periodKey < currentPeriod }

    /// The month that contains today, whichever month is selected for viewing.
    var currentMonth: BudgetMonth { months.first { $0.periodKey == currentPeriod } ?? month }

    var cashOutlook: CashOutlook {
        let current = currentMonth
        return CashOutlook(months: months, current: current, today: today(),
                           rollover: rolloverStatus(for: current), scheduled: Set(planningRules.bills.keys),
                           calendar: budgetCalendar)
    }

    func rollover(for month: BudgetMonth) -> Decimal? {
        rolloverStatus(for: month, includingTentative: false).confirmedAmount
    }

    func rolloverStatus(for month: BudgetMonth, includingTentative: Bool = true) -> MonthRollover {
        guard let previousKey = BudgetPeriod.utc.date(byAdding: .month, value: -1, to: month.periodKey),
              let previous = months.first(where: { $0.periodKey == previousKey }) else { return .unavailable }
        let wasReviewed = previous.reviewedTotalsData != nil
        let canBeConfirmed = isFinished(previous) && wasReviewed
        guard canBeConfirmed || includingTentative else { return .unavailable }

        let liveTotals = reviewTotals(for: previous)
        if canBeConfirmed, previous.reviewedTotals == liveTotals {
            return .confirmed(liveTotals.net)
        }
        guard includingTentative,
              wasReviewed || liveTotals.rollover != nil
                || previous.envelopes.contains(where: { !$0.transactions.isEmpty || $0.contributed != 0 }) else {
            return .unavailable
        }
        return .tentative(liveTotals.net, previousMonth: previous.periodKey, needsReview: wasReviewed)
    }

    func reviewSummary(for month: BudgetMonth) -> (totals: MonthReviewTotals, rollover: MonthRollover) {
        let rollover = rolloverStatus(for: month)
        return (reviewTotals(for: month, confirmedRollover: rollover.confirmedAmount), rollover)
    }

    func reviewTotals(for month: BudgetMonth) -> MonthReviewTotals {
        reviewTotals(for: month, confirmedRollover: rollover(for: month))
    }

    private func reviewTotals(for month: BudgetMonth, confirmedRollover: Decimal?) -> MonthReviewTotals {
        let plan = MonthlyPlanTotals(month: month, groups: BudgetGroup.planGroups)
        let income = MonthlyPlanTotals(month: month, groups: [.income]).total
        return MonthReviewTotals(plan: plan, income: income, rollover: confirmedRollover)
    }

    func closeMonth(_ month: BudgetMonth, reviewing totals: MonthReviewTotals) -> Bool {
        guard isFinished(month), months.contains(where: { $0 === month }),
              totals == reviewTotals(for: month),
              let data = try? JSONEncoder().encode(totals) else { return false }
        month.reviewedTotalsData = data
        return persist()
    }

    func reopenMonth(_ month: BudgetMonth) -> Bool {
        guard isFinished(month), months.contains(where: { $0 === month }),
              month.reviewedTotalsData != nil else { return false }
        month.reviewedTotalsData = nil
        return persist()
    }

    var activeMonthInterval: DateInterval {
        budgetCalendar.dateInterval(of: .month, for: month.periodKey)!
    }
    var defaultEntryDate: Date {
        defaultEntryDate(for: month)
    }

    func defaultEntryDate(for month: BudgetMonth) -> Date {
        let date = today()
        return BudgetPeriod.key(for: date, calendar: budgetCalendar) == month.periodKey
            ? date : budgetCalendar.dateInterval(of: .month, for: month.periodKey)!.start
    }

    func selectYear(_ year: Int, among months: [BudgetMonth]? = nil) {
        guard year != self.year else { return }
        let availableMonths = periods(in: year, among: months ?? self.months)
        let monthNumber = BudgetPeriod.utc.component(.month, from: month.periodKey)
        let matchingMonth = availableMonths.first { BudgetPeriod.utc.component(.month, from: $0) == monthNumber }
        if let start = matchingMonth ?? availableMonths.last {
            selectMonth(start)
        }
    }

    func selectMonth(_ start: Date) {
        let key = BudgetPeriod.key(for: start, calendar: budgetCalendar)
        guard key != month.periodKey, let selected = months.first(where: { $0.periodKey == key }) else { return }
        endNoteEditing()
        withMutation(keyPath: \.purchases) {
            cachedPurchases = nil
            categorySnapshot = nil
            inspectedPurchases = nil
        }
        month = selected
        refreshTransactionHistory()
    }

    var purchases: [Purchase] {
        access(keyPath: \.purchases)
        if let cachedPurchases { return cachedPurchases }
        let rows = Self.purchases(in: month)
        cachedPurchases = rows
        return rows
    }

    private static func purchases(in month: BudgetMonth) -> [Purchase] {
        month.envelopes.filter { $0.pocket.group != .income }
            .flatMap { $0.transactions.filter(\.isPurchase).map(\.purchase) }.sorted(by: purchaseOrder)
    }

    func recentPurchasesForMerchantSuggestions() -> [Purchase] {
        let limit = 500
        var descriptor = FetchDescriptor<BankTransaction>(
            predicate: #Predicate { $0.originalPurchaseID == nil && $0.merchant != "" },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        descriptor.fetchLimit = limit
        return (try? context.fetch(descriptor))?.filter(\.isPurchase).map(\.purchase) ?? Array(purchases.prefix(limit))
    }

    func categoryHistory(through date: Date) -> [Purchase] {
        access(keyPath: \.purchases)
        if let categorySnapshot, categorySnapshot.date == date { return categorySnapshot.rows }
        guard let monthStart = budgetCalendar.dateInterval(of: .month, for: date)?.start,
              let start = budgetCalendar.date(byAdding: .month, value: -11, to: monthStart) else { return [] }
        let descriptor = FetchDescriptor<BankTransaction>(
            predicate: #Predicate { $0.originalPurchaseID == nil && $0.date >= start && $0.date <= date },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        guard let records = try? context.fetch(descriptor) else { return [] }
        let rows = records.filter(\.isPurchase).map(\.purchase)
        categorySnapshot = (date, rows)
        return rows
    }

    func purchases(for pocket: Pocket) -> [Purchase] {
        access(keyPath: \.purchases)
        if let inspectedPurchases, inspectedPurchases.pocket == pocket { return inspectedPurchases.rows }
        let rows = (envelope(pocket)?.transactions ?? []).filter(\.isPurchase).map(\.purchase).sorted(by: Self.purchaseOrder)
        inspectedPurchases = (pocket, rows)
        return rows
    }

    private static func purchaseOrder(_ lhs: Purchase, _ rhs: Purchase) -> Bool {
        lhs.date > rhs.date
    }

    private func updatePurchaseSnapshot(_ purchase: Purchase) {
        withMutation(keyPath: \.purchases) {
            categorySnapshot = nil
            inspectedPurchases = nil
            if let index = cachedPurchases?.firstIndex(where: { $0.id == purchase.id }),
               cachedPurchases?[index].date == purchase.date {
                cachedPurchases?[index] = purchase
            } else {
                // Load and sort on demand after an insertion or a date change.
                cachedPurchases = nil
            }
        }
    }

    @discardableResult
    func save(_ account: BankAccount) -> Bool {
        let name = account.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return false }
        let existing = accounts.first { $0.id == account.id }
        let row = existing ?? account
        row.name = name
        row.institution = account.institution.trimmingCharacters(in: .whitespacesAndNewlines)
        row.kind = account.kind
        if existing == nil { context.insert(row) }
        guard persist() else { return false }
        if existing == nil { accounts.append(row) }
        accounts.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return true
    }

    var available: Int { month.available }
    func planned(_ pocket: Pocket) -> Int { month.planned(pocket) }

    func progress(_ pocket: Pocket) -> Int { month.progress(pocket) }

    func receipts(for pocket: Pocket) -> [IncomeReceipt] {
        guard pocket.group == .income else { return [] }
        return (envelope(pocket)?.transactions ?? []).map(\.receipt).sorted { $0.date > $1.date }
    }

    var transactionEntries: [TransactionEntry] {
        transactionEntries(for: month)
    }

    func transactionEntries(for month: BudgetMonth) -> [TransactionEntry] {
        _ = refundRevision
        let credits: [TransactionEntry] = month.envelopes.flatMap { envelope in
            if envelope.pocket.group == .income {
                return envelope.transactions.map { TransactionEntry($0.receipt) }
            }
            return envelope.transactions.compactMap { row in
                row.refund.map { TransactionEntry($0, merchant: row.merchant, category: row.category, pocket: envelope.pocket) }
            }
        }
        let purchases = month === self.month ? self.purchases : Self.purchases(in: month)
        return purchases.map(TransactionEntry.init) + credits + transferEntries(for: month)
    }

    private func transferEntries(for month: BudgetMonth) -> [TransactionEntry] {
        _ = transferRevision
        let interval = budgetCalendar.dateInterval(of: .month, for: month.periodKey)!
        let start = interval.start, end = interval.end
        let descriptor = FetchDescriptor<BankTransfer>(predicate: #Predicate { $0.date >= start && $0.date < end })
        let cards = Set(accounts.filter { $0.kind == .creditCard }.map(\.id))
        return (try? context.fetch(descriptor))?.map { row in
            TransactionEntry(row.transfer, title: cards.contains(row.toAccountID) ? "Credit card payment" : "Transfer")
        } ?? []
    }

    func assigned(_ pocket: Pocket) -> Int {
        if pocket.group == .savings, let row = envelope(pocket) { return row.openingBalance + row.contributed }
        return planned(pocket)
    }

    func balance(_ pocket: Pocket) -> Decimal {
        Decimal(assigned(pocket)) - Decimal(month.spent(pocket))
    }

    func balance(_ group: BudgetGroup) -> Decimal {
        month.envelopes.map(\.pocket)
            .filter { $0.group == group }
            .reduce(0) { $0 + balance($1) }
    }

    @discardableResult
    func changePlan(to cents: Int, for pocket: Pocket) -> Bool {
        guard let row = envelope(pocket), cents >= row.contributed else { return false }
        if pocket.group == .income {
            let otherExpected = month.envelopes
                .filter { $0.pocket.group == .income && $0.pocket != pocket }
                .reduce(0) { $0 + $1.planned }
            guard cents <= Int.max - otherExpected else { return false }
        } else {
            let change = cents - planned(pocket)
            guard change <= 0 || change <= available else { return false }
            month.available -= change
        }
        row.planned = cents
        return persist()
    }

    @discardableResult
    func contribute(_ cents: Int, to pocket: Pocket) -> Bool {
        guard pocket.group == .savings, let saving = envelope(pocket),
              cents > 0, cents <= planned(pocket) - saving.contributed,
              cents <= Int.max - month.envelopes.reduce(0, { $0 + $1.openingBalance + $1.contributed }) else { return false }
        saving.contributed += cents
        return persist()
    }

    /// Saves a purchase. `outcomes` records how the person chose each field, which locks
    /// those fields against any layer and feeds the correction log.
    @discardableResult
    func save(_ purchase: Purchase, preservingNotes: Bool = false, outcomes: [SuggestionOutcome] = []) -> Bool {
        let saved: Bool
        do {
            let row = try transaction(purchase.id)
            if let row {
                saved = editTransaction(purchase, row: row, preservingNotes: preservingNotes)
            } else {
                saved = write(purchase, row: nil)
            }
        } catch { return false }
        if saved { record(outcomes, for: purchase.id) }
        return saved
    }

    /// Logs suggestion outcomes and locks their fields. A failed log never undoes the saved purchase.
    func record(_ outcomes: [SuggestionOutcome], for id: UUID) {
        guard !outcomes.isEmpty, let row = try? transaction(id) else { return }
        let now = today()
        for outcome in outcomes {
            context.insert(SuggestionEvent(outcome, transactionID: id, date: now))
        }
        row.lockedFields.formUnion(outcomes.map(\.field))
        _ = persist()
    }

    func lockedFields(for id: UUID) -> Set<SuggestionField> {
        (try? transaction(id))?.lockedFields ?? []
    }

    func suggestionEvents(for id: UUID? = nil) -> [SuggestionEvent] {
        var descriptor = FetchDescriptor<SuggestionEvent>(sortBy: [SortDescriptor(\.date)])
        if let id { descriptor.predicate = #Predicate { $0.transactionID == id } }
        return (try? context.fetch(descriptor)) ?? []
    }

    private func write(_ purchase: Purchase, row: BankTransaction?, restoring: Bool = false) -> Bool {
        let month = activeMonthInterval
        let hasDetails = purchase.cents > 0
            && !purchase.merchant.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !purchase.category.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard let account = accounts.first(where: { $0.id == purchase.accountID }),
              let envelope = envelope(purchase.pocket),
              purchase.pocket.group != .income,
              hasDetails || restoring,
              row?.date == purchase.date || (purchase.date >= month.start && purchase.date < month.end)
                || transactionHistory.isUndoing || transactionHistory.isRedoing else { return false }

        if let row, purchase.cents != row.cents || purchase.date != row.date || purchase.pocket != row.envelope.pocket {
            guard let refunds = try? linkedRefundRows(for: row.id) else { return false }
            if !refunds.isEmpty {
                let refunded = refunds.reduce(0) { $0 + $1.cents }
                let purchaseDay = budgetCalendar.startOfDay(for: purchase.date)
                guard purchase.pocket == row.envelope.pocket, purchase.cents >= refunded,
                      refunds.allSatisfy({ $0.date >= purchaseDay }) else { return false }
            }
        }
        if purchase.cents > (row?.cents ?? 0) {
            let otherSpending = self.month.envelopes.lazy.filter { $0.pocket.group != .income }
                .flatMap(\.transactions).filter { $0.id != purchase.id && $0.isPurchase }
                .reduce(0) { $0 + $1.cents }
            guard purchase.cents <= Int.max - otherSpending else { return false }
        }

        if let row {
            if row.account !== account { row.account = account }
            if row.envelope !== envelope { row.envelope = envelope }
            row.merchant = purchase.merchant
            row.category = purchase.category
            row.notes = purchase.notes
            row.cents = purchase.cents
            row.date = purchase.date
        } else {
            context.insert(BankTransaction(id: purchase.id, account: account, envelope: envelope, date: purchase.date,
                                           cents: purchase.cents, merchant: purchase.merchant, category: purchase.category,
                                           notes: purchase.notes))
        }
        guard persist() else { return false }
        updatePurchaseSnapshot(purchase)
        return true
    }

    func deletePurchase(_ id: Purchase.ID) -> Bool {
        guard let row = try? transaction(id), row.envelope.month === month, row.isPurchase,
              let refunds = try? linkedRefundRows(for: id), refunds.isEmpty else { return false }
        let purchase = row.purchase
        context.delete(row)
        guard persist() else { return false }
        withMutation(keyPath: \.purchases) {
            cachedPurchases?.removeAll { $0.id == id }
            categorySnapshot = nil
            inspectedPurchases = nil
        }
        endNoteEditing()
        registerTransactionUndo { _ = $0.restorePurchase(purchase) }
        return true
    }

    private func restorePurchase(_ purchase: Purchase) -> Bool {
        guard write(purchase, row: nil, restoring: true) else { return false }
        registerTransactionUndo { _ = $0.deletePurchase(purchase.id) }
        return true
    }

    private func transaction(_ id: UUID) throws -> BankTransaction? {
        var descriptor = FetchDescriptor<BankTransaction>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    func purchase(withID id: Purchase.ID) -> Purchase? {
        guard let row = try? transaction(id), row.envelope.month === month,
              row.isPurchase else { return nil }
        return row.purchase
    }

    func editTransaction(_ purchase: Purchase, preservingNotes: Bool = false) -> Bool {
        guard let row = try? transaction(purchase.id) else { return false }
        return editTransaction(purchase, row: row, preservingNotes: preservingNotes)
    }

    func editNotes(_ text: String, for id: UUID) -> Bool {
        guard let row = try? transaction(id) else { return false }
        var purchase = row.purchase
        purchase.notes = text.isEmpty ? nil : text
        return editTransaction(purchase, row: row, typingNotes: true)
    }

    func endNoteEditing() { continuousNoteID = nil }

    private func editTransaction(_ draft: Purchase, row: BankTransaction, typingNotes: Bool = false,
                                 preservingNotes: Bool = false) -> Bool {
        guard row.envelope.month === month, row.isPurchase else { return false }
        let previous = row.purchase
        var purchase = draft
        if preservingNotes { purchase.notes = previous.notes }
        guard previous != purchase else { return true }
        guard write(purchase, row: row) else { return false }
        if typingNotes && continuousNoteID == purchase.id { return true }
        continuousNoteID = typingNotes ? purchase.id : nil
        registerTransactionUndo { _ = $0.editTransaction(previous) }
        return true
    }

    private func registerTransactionUndo(_ action: @escaping (Budget) -> Void) {
        let recording = !transactionHistory.isUndoing && !transactionHistory.isRedoing
        if recording { transactionHistory.beginUndoGrouping() }
        transactionHistory.registerUndo(withTarget: self, handler: action)
        if recording {
            transactionHistory.endUndoGrouping()
            refreshTransactionHistory()
        }
    }

    func undoTransaction() {
        endNoteEditing()
        transactionHistory.undo()
        refreshTransactionHistory()
    }

    func redoTransaction() {
        endNoteEditing()
        transactionHistory.redo()
        refreshTransactionHistory()
    }

    private func refreshTransactionHistory() {
        canUndoTransaction = transactionHistory.canUndo
        canRedoTransaction = transactionHistory.canRedo
    }

    @discardableResult
    func save(_ receipt: IncomeReceipt) -> Bool {
        let month = activeMonthInterval
        guard receipt.pocket.group == .income, receipt.cents > 0 else { return false }
        guard let account = accounts.first(where: { $0.id == receipt.accountID }),
              let envelope = envelope(receipt.pocket) else { return false }
        let otherIncome = self.month.envelopes.filter { $0.pocket.group == .income }
            .flatMap(\.transactions).filter { $0.id != receipt.id }.reduce(0) { $0 + $1.cents }
        guard receipt.cents <= Int.max - otherIncome else { return false }
        let previous: BankTransaction?
        do { previous = try transaction(receipt.id) } catch { return false }
        guard previous == nil || previous?.envelope.month === self.month,
              previous?.date == receipt.date || (receipt.date >= month.start && receipt.date < month.end) else { return false }
        let (updatedAvailable, overflow) = available.addingReportingOverflow(receipt.cents - (previous?.cents ?? 0))
        guard !overflow else { return false }
        if let row = previous {
            guard row.envelope.pocket.group == .income else { return false }
            row.account = account
            row.envelope = envelope
            row.date = receipt.date
            row.cents = receipt.cents
        } else {
            context.insert(BankTransaction(id: receipt.id, account: account, envelope: envelope, date: receipt.date, cents: receipt.cents))
        }
        self.month.available = updatedAvailable
        return persist()
    }

    func deleteIncome(_ id: IncomeReceipt.ID) -> Bool {
        guard let row = try? transaction(id), row.envelope.month === month,
              row.envelope.pocket.group == .income else { return false }
        let (updatedAvailable, overflow) = available.subtractingReportingOverflow(row.cents)
        guard !overflow else { return false }
        context.delete(row)
        month.available = updatedAvailable
        return persist()
    }

    func originalPurchase(for refund: PurchaseRefund) -> Purchase? {
        guard let row = try? transaction(refund.purchaseID), row.isPurchase else { return nil }
        return row.purchase
    }

    func linkedRefunds(for id: Purchase.ID) -> [PurchaseRefund] {
        _ = refundRevision
        return (try? linkedRefundRows(for: id))?.compactMap(\.refund) ?? []
    }

    private func linkedRefundRows(for id: Purchase.ID) throws -> [BankTransaction] {
        let originalID: UUID? = id
        return try context.fetch(FetchDescriptor<BankTransaction>(
            predicate: #Predicate { $0.originalPurchaseID == originalID },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        ))
    }

    func refundDateRange(for purchase: Purchase) -> ClosedRange<Date> {
        let start = budgetCalendar.startOfDay(for: purchase.date)
        let lastPeriod = months.last?.periodKey ?? month.periodKey
        let end = budgetCalendar.dateInterval(of: .month, for: lastPeriod)!.end.addingTimeInterval(-1)
        return start...max(start, end)
    }

    func defaultRefundDate(for purchase: Purchase) -> Date {
        let range = refundDateRange(for: purchase)
        return max(range.lowerBound, min(range.upperBound, today()))
    }

    func save(_ refund: PurchaseRefund, allowingDuplicate: Bool = false) -> RefundSaveResult {
        do {
            let row = try transaction(refund.id)
            guard row == nil || row?.originalPurchaseID == refund.purchaseID else { return .invalid }
            let previous = row?.refund
            if previous == refund { return .saved }
            return try updateRefund(refund, replacing: previous, allowingDuplicate: allowingDuplicate)
        } catch { return .invalid }
    }

    func deleteRefund(_ id: PurchaseRefund.ID) -> Bool {
        guard let row = try? transaction(id), let refund = row.refund else { return false }
        return (try? updateRefund(nil, replacing: refund, allowingDuplicate: true)) == .saved
    }

    private func updateRefund(_ refund: PurchaseRefund?, replacing previous: PurchaseRefund?,
                              allowingDuplicate: Bool) throws -> RefundSaveResult {
        guard let id = refund?.id ?? previous?.id else { return .invalid }
        let row = try transaction(id)
        // Refunds can be opened from either month. Undo only applies to the version it recorded.
        guard row == nil ? previous == nil : previous != nil && row?.refund == previous else { return .invalid }
        if let refund {
            let result = try writeRefund(refund, row: row, allowingDuplicate: allowingDuplicate)
            guard result == .saved else { return result }
        } else if let row {
            context.delete(row)
            guard persist() else { return .invalid }
        }
        refundRevision &+= 1
        endNoteEditing()
        registerTransactionUndo { budget in
            _ = try? budget.updateRefund(previous, replacing: refund, allowingDuplicate: true)
        }
        return .saved
    }

    private func writeRefund(_ refund: PurchaseRefund, row: BankTransaction?,
                             allowingDuplicate: Bool) throws -> RefundSaveResult {
        guard let original = try transaction(refund.purchaseID), original.isPurchase,
              refund.cents > 0, refundDateRange(for: original.purchase).contains(refund.date),
              let account = accounts.first(where: { $0.id == refund.accountID }) else { return .invalid }
        let otherRefunds = try linkedRefundRows(for: original.id).filter { $0.id != refund.id }
        let refunded = otherRefunds.reduce(0) { $0 + $1.cents }
        guard refund.cents <= original.cents - refunded else { return .invalid }
        if !allowingDuplicate, otherRefunds.contains(where: {
            $0.cents == refund.cents && $0.account.id == refund.accountID
                && budgetCalendar.isDate($0.date, inSameDayAs: refund.date)
        }) { return .duplicate }

        let period = BudgetPeriod.key(for: refund.date, calendar: budgetCalendar)
        let existing = months.first { $0.periodKey == period }
        if let existing {
            let otherCredits = existing.envelopes.lazy.flatMap(\.transactions)
                .filter { $0.originalPurchaseID != nil && $0.id != refund.id }.reduce(0) { $0 + $1.cents }
            guard refund.cents <= Int.max - otherCredits else { return .invalid }
        }
        let target = existing ?? BudgetMonth(start: period, available: 0)
        if existing == nil {
            context.insert(target)
            target.backfillEnvelopes(envelopes, in: context)
        }
        guard let envelope = target.envelope(original.envelope.pocket) else {
            context.rollback()
            return .invalid
        }
        if let row {
            row.envelope = envelope
            row.account = account
            row.date = refund.date
            row.cents = refund.cents
        } else {
            context.insert(BankTransaction(id: refund.id, account: account, envelope: envelope, date: refund.date,
                                           cents: refund.cents, merchant: original.merchant, category: original.category,
                                           originalPurchaseID: original.id))
        }
        guard persist() else { return .invalid }
        if existing == nil {
            months = (months + [target]).sorted { $0.periodKey < $1.periodKey }
        }
        return .saved
    }

    var transferDateRange: ClosedRange<Date> {
        let first = months.first?.start ?? monthStart
        let endOfToday = budgetCalendar.dateInterval(of: .day, for: today())!.end.addingTimeInterval(-1)
        return first...endOfToday
    }

    var defaultTransferDate: Date { min(defaultEntryDate, today()) }

    func canRecordTransfer(on date: Date) -> Bool {
        guard transferDateRange.contains(date) else { return false }
        let period = BudgetPeriod.key(for: date, calendar: budgetCalendar)
        return months.contains { $0.periodKey == period }
    }

    func save(_ transfer: AccountTransfer, allowingDuplicate: Bool = false) -> TransferSaveResult {
        guard transfer.cents > 0, transfer.fromAccountID != transfer.toAccountID,
              accounts.contains(where: { $0.id == transfer.fromAccountID }),
              accounts.contains(where: { $0.id == transfer.toAccountID }),
              canRecordTransfer(on: transfer.date) else { return .invalid }
        do {
            let row = try transferRecord(transfer.id)
            let previous = row?.transfer
            if previous == transfer { return .saved }
            if !allowingDuplicate, try hasMatchingTransfer(transfer) { return .duplicate }
            return replaceTransfer(previous, with: transfer) ? .saved : .failed
        } catch { return .failed }
    }

    func deleteTransfer(_ id: AccountTransfer.ID) -> Bool {
        guard let row = try? transferRecord(id) else { return false }
        return replaceTransfer(row.transfer, with: nil)
    }

    private func transferRecord(_ id: UUID) throws -> BankTransfer? {
        var descriptor = FetchDescriptor<BankTransfer>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    private func hasMatchingTransfer(_ transfer: AccountTransfer) throws -> Bool {
        let day = budgetCalendar.dateInterval(of: .day, for: transfer.date)!
        let start = day.start, end = day.end
        let id = transfer.id, source = transfer.fromAccountID, destination = transfer.toAccountID, cents = transfer.cents
        var descriptor = FetchDescriptor<BankTransfer>(predicate: #Predicate {
            $0.id != id && $0.fromAccountID == source && $0.toAccountID == destination
                && $0.cents == cents && $0.date >= start && $0.date < end
        })
        descriptor.fetchLimit = 1
        return try !context.fetch(descriptor).isEmpty
    }

    private func replaceTransfer(_ previous: AccountTransfer?, with transfer: AccountTransfer?) -> Bool {
        guard let id = transfer?.id ?? previous?.id else { return false }
        let row: BankTransfer?
        do { row = try transferRecord(id) } catch { return false }
        // An undo in one month's history must preserve any later edit made in another month.
        guard row?.transfer == previous else { return false }
        if let transfer {
            if let row { row.update(from: transfer) }
            else { context.insert(BankTransfer(transfer)) }
        } else if let row {
            context.delete(row)
        }
        guard persist() else { return false }
        transferRevision &+= 1
        endNoteEditing()
        registerTransactionUndo { _ = $0.replaceTransfer(transfer, with: previous) }
        return true
    }

    // MARK: Envelopes

    /// Envelopes that can receive new plans and transactions.
    var activeEnvelopes: [Pocket] { envelopes.filter { !$0.isArchived } }

    func envelope(withID id: String) -> Pocket? {
        envelopes.first { $0.rawValue == id }
    }

    static let maximumEnvelopeTitleLength = 40

    /// Returns a trimmed name, or nil when it is empty, too long or already used by another envelope.
    func validEnvelopeTitle(_ title: String, excluding pocket: Pocket? = nil) -> String? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= Self.maximumEnvelopeTitleLength else { return nil }
        let taken = envelopes.contains { other in
            other != pocket && other.title.compare(trimmed, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
        }
        return taken ? nil : trimmed
    }

    /// Creates an envelope or income source and adds an empty row for it to every budget month.
    @discardableResult
    func createEnvelope(title: String, group: BudgetGroup, symbol: String, goalTarget: Int? = nil) -> Pocket? {
        guard let title = validEnvelopeTitle(title), !symbol.isEmpty,
              goalTarget.map({ $0 > 0 }) ?? true else { return nil }
        let definition = Pocket.Definition(id: Pocket.newCustomID(), title: title, group: group, symbol: symbol,
                                           goalTarget: group == .savings ? goalTarget : nil,
                                           sortIndex: (envelopes.compactMap { EnvelopeRegistry.shared.definition(for: $0.rawValue)?.sortIndex }.max() ?? -1) + 1)
        let pocket = Pocket.stored(definition.id)
        let all = envelopes + [pocket]
        context.insert(EnvelopeDefinition(definition))
        do {
            for month in try context.fetch(FetchDescriptor<BudgetMonth>()) {
                context.insert(EnvelopePlan(pocket: pocket, planned: 0, openingBalance: 0, contributed: 0, month: month))
                month.envelopeSet = BudgetMonth.envelopeSet(for: all)
            }
        } catch {
            context.rollback()
            return nil
        }
        guard persist() else { return nil }
        EnvelopeRegistry.shared.register([definition])
        envelopes = all
        return pocket
    }

    /// Renames an envelope or changes its symbol or goal. Its group stays fixed so that closed
    /// month reviews keep their totals.
    @discardableResult
    func updateEnvelope(_ pocket: Pocket, title: String, symbol: String, goalTarget: Int?) -> Bool {
        guard let title = validEnvelopeTitle(title, excluding: pocket), !symbol.isEmpty,
              goalTarget.map({ $0 > 0 }) ?? true else { return false }
        return changeDefinition(pocket) { row in
            row.title = title
            row.symbol = symbol
            row.goalTarget = row.group == .savings ? goalTarget : nil
        }
    }

    /// Archived envelopes leave the pickers and stay visible only in months that hold money or
    /// transactions for them. Nothing is deleted, and archiving can be undone.
    @discardableResult
    func setArchived(_ pocket: Pocket, _ archived: Bool) -> Bool {
        if archived, pocket.group == .income,
           !activeEnvelopes.contains(where: { $0 != pocket && $0.group == .income }) { return false }
        return changeDefinition(pocket) { $0.isArchived = archived }
    }

    private func changeDefinition(_ pocket: Pocket, _ change: (EnvelopeDefinition) -> Void) -> Bool {
        let id = pocket.rawValue
        guard envelopes.contains(pocket),
              let row = try? context.fetch(FetchDescriptor<EnvelopeDefinition>(predicate: #Predicate { $0.id == id })).first
        else { return false }
        change(row)
        let definition = row.definition
        guard persist() else { return false }
        EnvelopeRegistry.shared.register([definition])
        withMutation(keyPath: \.purchases) {
            cachedPurchases = nil
            categorySnapshot = nil
            inspectedPurchases = nil
        }
        return true
    }

    private func persist() -> Bool {
        do {
            try context.save()
            return true
        } catch {
            context.rollback()
            return false
        }
    }
}
