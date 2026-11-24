import Foundation

struct IncomeReceipt: Identifiable, Equatable, Codable {
    var id = UUID()
    var pocket: Pocket
    var cents: Int
    var date: Date
    var accountID: UUID
}

extension IncomeReceipt {
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        pocket = try values.decode(Pocket.self, forKey: .pocket)
        cents = try values.decode(Int.self, forKey: .cents)
        date = try values.decode(Date.self, forKey: .date)
        accountID = try values.decodeIfPresent(UUID.self, forKey: .accountID) ?? BankAccount.manualID
    }
}
