import Foundation

struct PurchaseDraft {
    private let id: UUID
    var merchant: String
    var amount: String
    var category: String?
    var pocket: Pocket?
    var accountID: UUID?
    var date: Date

    init(original: Purchase?, defaultDate: Date) {
        id = original?.id ?? UUID()
        merchant = original?.merchant ?? ""
        amount = original.map { editAmount($0.cents) } ?? ""
        category = original?.category
        pocket = original?.pocket
        accountID = original?.accountID
        date = original?.date ?? defaultDate
    }

    var cents: Int? { parseCents(amount) }

    func purchase(notes: String) -> Purchase? {
        let name = merchant.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let cents, cents > 0, let category,
              !category.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let pocket, let accountID else { return nil }
        return Purchase(id: id, merchant: name, cents: cents, category: category, pocket: pocket,
                        date: date, notes: notes.isEmpty ? nil : notes, accountID: accountID)
    }
}
