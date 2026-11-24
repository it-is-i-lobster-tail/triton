import Foundation
import SwiftData

struct AccountTransfer: Equatable, Identifiable {
    var id = UUID()
    var fromAccountID: UUID
    var toAccountID: UUID
    var cents: Int
    var date: Date
    var pocket: Pocket?
}

enum TransferSaveResult: Equatable {
    case saved
    case duplicate
    case invalid
    case failed
}

/// One ledger record supplies both account postings.
@Model
final class BankTransfer {
    @Attribute(.unique) private(set) var id: UUID
    var fromAccountID: UUID
    var toAccountID: UUID
    var cents: Int
    var date: Date
    var pocketID: String?

    init(_ transfer: AccountTransfer) {
        id = transfer.id
        fromAccountID = transfer.fromAccountID
        toAccountID = transfer.toAccountID
        cents = transfer.cents
        date = transfer.date
        pocketID = transfer.pocket?.rawValue
    }

    var transfer: AccountTransfer {
        AccountTransfer(id: id, fromAccountID: fromAccountID, toAccountID: toAccountID,
                        cents: cents, date: date, pocket: pocketID.flatMap(Pocket.init(rawValue:)))
    }

    func update(from transfer: AccountTransfer) {
        fromAccountID = transfer.fromAccountID
        toAccountID = transfer.toAccountID
        cents = transfer.cents
        date = transfer.date
        pocketID = transfer.pocket?.rawValue
    }
}
