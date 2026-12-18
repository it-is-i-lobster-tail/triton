import Foundation

enum PlanSheet: Identifiable {
    case account(BankAccount?)
    case purchase(Purchase?, Pocket?)
    case refund(Purchase, PurchaseRefund?)
    case transfer(AccountTransfer?, scopedAccountID: UUID? = nil)
    case planning(Pocket)
    case contribution(Pocket)
    case income(Pocket, IncomeReceipt?)
    case monthReview(BudgetMonth)
    case envelope(BudgetGroup, Pocket?)
    case envelopeRule(Pocket)
    case planRules

    var id: String {
        switch self {
        case let .account(account): account?.id.uuidString ?? "new-account"
        case let .purchase(purchase, _): purchase?.id.uuidString ?? "new-purchase"
        case let .refund(purchase, refund): refund?.id.uuidString ?? "new-refund-" + purchase.id.uuidString
        case let .transfer(transfer, _): transfer?.id.uuidString ?? "new-transfer"
        case let .planning(pocket): "plan-" + pocket.rawValue
        case let .contribution(pocket): "save-" + pocket.rawValue
        case let .income(pocket, receipt): receipt?.id.uuidString ?? "income-" + pocket.rawValue
        case let .monthReview(month): "month-review-\(month.periodKey.timeIntervalSinceReferenceDate)"
        case let .envelope(group, pocket): pocket.map { "envelope-" + $0.rawValue } ?? "new-envelope-" + group.rawValue
        case let .envelopeRule(pocket): "rule-" + pocket.rawValue
        case .planRules: "plan-rules"
        }
    }
}
