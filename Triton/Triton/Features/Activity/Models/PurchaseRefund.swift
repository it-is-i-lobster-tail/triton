import Foundation

struct PurchaseRefund: Identifiable, Equatable {
    var id = UUID()
    let purchaseID: Purchase.ID
    var cents: Int
    var date: Date
    var accountID: UUID
}

enum RefundSaveResult: Equatable {
    case saved
    case duplicate
    case invalid
}
