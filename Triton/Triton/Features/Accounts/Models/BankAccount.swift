import Foundation
import SwiftData

@Model
final class BankAccount {
    enum Kind: String, CaseIterable, Identifiable, Codable {
        case checking = "Checking"
        case savings = "Savings"
        case moneyMarket = "Money Market"
        case creditCard = "Credit Card"
        case loan = "Loan"
        case mortgage = "Mortgage"
        case other = "Other"

        var title: String {
            switch self {
            case .savings: "Saving"
            case .creditCard: "Credit"
            default: rawValue
            }
        }

        var symbolName: String {
            switch self {
            case .checking: "building.columns"
            case .savings: "banknote"
            case .moneyMarket: "chart.line.uptrend.xyaxis"
            case .creditCard: "creditcard"
            case .loan: "doc.text"
            case .mortgage: "house"
            case .other: "wallet.bifold"
            }
        }

        var id: Self { self }
    }

    static let manualID = UUID(uuidString: "B686DF1D-F566-4465-9D1E-797C454C292A")!
    static let rosieSavingID = UUID(uuidString: "62701F37-3BDD-4924-BC32-93EE043E8A42")!
    static let rosieCreditCardID = UUID(uuidString: "2B435BB0-4F9A-49E4-A12B-A3D7631AA4AD")!

    @Relationship(deleteRule: .deny, inverse: \BankTransaction.account)
    var transactions: [BankTransaction] = []

    // SwiftData supplies the relational primary key. This stable ID also identifies legacy accounts.
    private(set) var id: UUID
    var name: String
    var institution: String
    var kind: Kind

    init(id: UUID = UUID(), name: String, institution: String, kind: Kind) {
        self.id = id
        self.name = name
        self.institution = institution
        self.kind = kind
    }
}
