import Foundation

/// Presents an existing ledger transaction in the activity list.
struct TransactionEntry: Identifiable {
    enum TransferSide: Hashable {
        case outgoing, incoming
    }

    enum Record {
        case purchase(Purchase)
        case deposit(IncomeReceipt)
        case refund(PurchaseRefund)
        case transfer(AccountTransfer, TransferSide?)
    }

    struct RowID: Hashable {
        let transactionID: UUID
        let transferSide: TransferSide?
    }

    static let unknownAccount = "Unknown account"

    let record: Record
    let id: UUID
    let date: Date
    let cents: Int
    let accountID: UUID
    let pocket: Pocket?
    let title: String
    let category: String
    let notesText: String

    init(_ purchase: Purchase) {
        record = .purchase(purchase)
        id = purchase.id
        date = purchase.date
        cents = purchase.cents
        accountID = purchase.accountID
        pocket = purchase.pocket
        title = purchase.merchant
        category = purchase.category
        notesText = purchase.notesText
    }

    init(_ receipt: IncomeReceipt) {
        record = .deposit(receipt)
        id = receipt.id
        date = receipt.date
        cents = receipt.cents
        accountID = receipt.accountID
        pocket = receipt.pocket
        title = receipt.pocket.title
        category = BudgetGroup.income.title
        notesText = ""
    }

    init(_ refund: PurchaseRefund, merchant: String, category: String, pocket: Pocket) {
        record = .refund(refund)
        id = refund.id
        date = refund.date
        cents = refund.cents
        accountID = refund.accountID
        self.pocket = pocket
        title = merchant
        self.category = category
        notesText = ""
    }

    init(_ transfer: AccountTransfer, title: String, side: TransferSide? = nil) {
        record = .transfer(transfer, side)
        id = transfer.id
        date = transfer.date
        cents = transfer.cents
        accountID = side == .incoming ? transfer.toAccountID : transfer.fromAccountID
        pocket = transfer.pocket
        self.title = title
        category = "Transfer"
        notesText = ""
    }

    static func entriesForDisplay(_ entries: [Self], account: UUID?, groupedByAccount: Bool) -> [Self] {
        guard account != nil || groupedByAccount else { return entries }
        return entries.flatMap { item -> [Self] in
            guard case let .transfer(transfer, _) = item.record else { return [item] }
            return [Self(transfer, title: item.title, side: .outgoing),
                    Self(transfer, title: item.title, side: .incoming)]
        }.filter { $0.matches(account: account) }
    }

    private var transferSide: TransferSide? {
        if case let .transfer(_, side) = record { return side }
        return nil
    }

    var rowID: RowID { RowID(transactionID: id, transferSide: transferSide) }

    var isCredit: Bool {
        switch record {
        case .purchase: false
        case .deposit, .refund: true
        case let .transfer(_, side): side == .incoming
        }
    }

    var isIncome: Bool {
        if case .deposit = record { return true }
        return false
    }

    var isTransfer: Bool {
        if case .transfer = record { return true }
        return false
    }

    var affectsSpending: Bool { !isIncome && !isTransfer }
    var envelopeTitle: String { pocket?.title ?? "" }

    var displayTitle: String {
        if case .refund = record { return "Refund · \(title)" }
        if isTransfer, let pocket { return "\(title) (\(pocket.title))" }
        return title
    }

    private var isNeutral: Bool { isTransfer && transferSide == nil }
    var signedCents: Int { isNeutral ? 0 : (isCredit ? cents : -cents) }
    fileprivate var amountSortValue: Int { isNeutral ? cents : signedCents }
    var amount: String { isNeutral ? money(cents) : (isCredit ? "+" : "") + money(signedCents) }
    var accessibleAmount: String { isNeutral ? amount : "\(amount) \(isCredit ? "credit" : "debit")" }

    func accountLabel(accountNames: [UUID: String]) -> String {
        if case let .transfer(transfer, nil) = record {
            return "\(accountNames[transfer.fromAccountID, default: Self.unknownAccount]) → \(accountNames[transfer.toAccountID, default: Self.unknownAccount])"
        }
        return accountNames[accountID, default: Self.unknownAccount]
    }

    func subtitle(accountNames: [UUID: String]) -> String {
        if case let .transfer(transfer, side) = record {
            let from = accountNames[transfer.fromAccountID, default: Self.unknownAccount]
            let to = accountNames[transfer.toAccountID, default: Self.unknownAccount]
            switch side {
            case .outgoing: return "To \(to)"
            case .incoming: return "From \(from)"
            case nil: return accountLabel(accountNames: accountNames)
            }
        }
        return isIncome || category == envelopeTitle ? category : category + " · " + envelopeTitle
    }

    func matches(account: UUID? = nil, from start: Date? = nil, through end: Date? = nil,
                 minimum: Int? = nil, maximum: Int? = nil, calendar: Calendar = .current) -> Bool {
        if let account, accountID != account {
            guard case let .transfer(transfer, nil) = record, transfer.toAccountID == account else { return false }
        }
        if let start, calendar.compare(date, to: start, toGranularity: .day) == .orderedAscending { return false }
        if let end, calendar.compare(date, to: end, toGranularity: .day) == .orderedDescending { return false }
        return cents >= (minimum ?? Int.min) && cents <= (maximum ?? Int.max)
    }

    func matchesSearch(_ query: String, accountNames: [UUID: String]) -> Bool {
        query.isEmpty || [displayTitle, category, envelopeTitle, notesText, accountLabel(accountNames: accountNames),
                          subtitle(accountNames: accountNames)].contains {
            $0.localizedCaseInsensitiveContains(query)
        }
    }
}

enum TransactionSortColumn {
    case date, merchant, category, envelope, notes, account, amount

    var initialOrder: SortOrder { self == .date || self == .amount ? .reverse : .forward }

    func sorted(_ entries: [TransactionEntry], order: SortOrder, accountNames: [UUID: String]) -> [TransactionEntry] {
        let comparator: KeyPathComparator<TransactionEntry>
        switch self {
        case .date: comparator = KeyPathComparator(\.date, order: order)
        case .merchant: comparator = KeyPathComparator(\.title, comparator: .localizedStandard, order: order)
        case .category: comparator = KeyPathComparator(\.category, comparator: .localizedStandard, order: order)
        case .envelope: comparator = KeyPathComparator(\.envelopeTitle, comparator: .localizedStandard, order: order)
        case .notes: comparator = KeyPathComparator(\.notesText, comparator: .localizedStandard, order: order)
        case .amount: comparator = KeyPathComparator(\.amountSortValue, order: order)
        case .account:
            let direction: ComparisonResult = order == .forward ? .orderedAscending : .orderedDescending
            return entries.sorted {
                $0.accountLabel(accountNames: accountNames)
                    .localizedStandardCompare($1.accountLabel(accountNames: accountNames)) == direction
            }
        }
        return entries.sorted(using: comparator)
    }
}
