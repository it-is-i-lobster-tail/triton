import Foundation

enum Pocket: String, CaseIterable, Identifiable, Codable {
    case housing, phoneBill, utilities, carInsurance, gas, groceries, transportation
    case dates, treats, videoGames, barsAndRestaurants
    case japan, emergency, paychecks, otherIncome

    var id: Self { self }

    var title: String {
        switch self {
        case .dates: "Dates"
        case .treats: "Everyday treats"
        case .housing: "Housing"
        case .phoneBill: "Phone bill"
        case .utilities: "Utilities"
        case .carInsurance: "Car insurance"
        case .gas: "Gas"
        case .groceries: "Groceries"
        case .transportation: "Transportation"
        case .videoGames: "Video games"
        case .barsAndRestaurants: "Bars and restaurants"
        case .japan: "Japan trip"
        case .emergency: "Emergency fund"
        case .paychecks: "Paychecks"
        case .otherIncome: "Other income"
        }
    }

    var group: BudgetGroup {
        switch self {
        case .dates, .treats, .videoGames, .barsAndRestaurants: .flexible
        case .housing, .phoneBill, .utilities, .carInsurance, .gas, .groceries, .transportation: .essentials
        case .japan, .emergency: .savings
        case .paychecks, .otherIncome: .income
        }
    }

    var symbol: String {
        switch self {
        case .dates: "heart"
        case .treats: "cup.and.saucer"
        case .housing: "house"
        case .phoneBill: "iphone"
        case .utilities: "bolt"
        case .carInsurance: "shield"
        case .gas: "fuelpump"
        case .groceries: "basket"
        case .transportation: "car"
        case .videoGames: "gamecontroller"
        case .barsAndRestaurants: "fork.knife"
        case .japan: "airplane"
        case .emergency: "umbrella"
        case .paychecks: "briefcase"
        case .otherIncome: "banknote"
        }
    }

    var goalTarget: Int? {
        switch self {
        case .japan: 300_000
        case .emergency: 600_000
        default: nil
        }
    }
}
