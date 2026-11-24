import Foundation

struct Purchase: Identifiable, Equatable, Codable {
    var id: UUID
    var merchant: String
    var cents: Int
    var category: String
    var pocket: Pocket
    var date: Date
    var notes: String?
    var accountID: UUID

    init(id: UUID = UUID(), merchant: String, cents: Int, category: String, pocket: Pocket, date: Date,
         notes: String? = nil, accountID: UUID) {
        self.id = id
        self.merchant = merchant
        self.cents = cents
        self.category = category
        self.pocket = pocket
        self.date = date
        self.notes = notes
        self.accountID = accountID
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        merchant = try values.decode(String.self, forKey: .merchant)
        cents = try values.decode(Int.self, forKey: .cents)
        category = try values.decode(String.self, forKey: .category)
        pocket = try values.decode(Pocket.self, forKey: .pocket)
        date = try values.decode(Date.self, forKey: .date)
        notes = try values.decodeIfPresent(String.self, forKey: .notes)
        accountID = try values.decodeIfPresent(UUID.self, forKey: .accountID) ?? BankAccount.manualID
    }

    var notesText: String { notes ?? "" }
}
