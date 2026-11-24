import Foundation

enum BudgetGroup: String, CaseIterable, Identifiable, Codable {
    case essentials, flexible, savings, income

    static let spendingGroups: [Self] = [.essentials, .flexible]
    static let planGroups: [Self] = spendingGroups + [.savings]

    var id: Self { self }

    var title: String {
        switch self {
        case .flexible: "Discretionary"
        case .essentials: "Non-Discretionary"
        case .savings: "Saving"
        case .income: "Income"
        }
    }

    var isSpending: Bool { self == .essentials || self == .flexible }

    var progressLabel: String {
        switch self {
        case .essentials, .flexible: "spent"
        case .savings: "saved"
        case .income: "received"
        }
    }

    var symbol: String {
        switch self {
        case .flexible: "cup.and.saucer"
        case .essentials: "basket"
        case .savings: "leaf"
        case .income: "tray.and.arrow.down"
        }
    }
}
