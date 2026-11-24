import Foundation

extension Budget {
    private static let emergencyFundStartMonth = 9
    private static let emergencyFundMonthlyCents = 5_000

    static var sampleHouseholdTransfers: [AccountTransfer] {
        let savings = [10_000, 30_000, 15_000, 20_000].enumerated().map { index, cents in
            AccountTransfer(fromAccountID: BankAccount.manualID, toAccountID: BankAccount.rosieSavingID,
                            cents: cents, date: householdDate(month: 8 + index, day: 15))
        }
        let emergencyFund = (emergencyFundStartMonth...11).map { month in
            AccountTransfer(fromAccountID: BankAccount.manualID, toAccountID: BankAccount.rosieSavingID,
                            cents: emergencyFundMonthlyCents, date: householdDate(month: month, day: 15),
                            pocket: .emergency)
        }
        return savings + emergencyFund + [
            AccountTransfer(fromAccountID: BankAccount.manualID, toAccountID: BankAccount.rosieCreditCardID,
                            cents: 50_000, date: sampleDate)
        ]
    }

    nonisolated private static func householdDate(month: Int, day: Int) -> Date {
        Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: month, day: day, hour: 12))!
    }

    private struct SamplePurchase {
        let day: Int
        let merchant: String
        let category: String
        let cents: Int
        let accountID: UUID

        var pocket: Pocket {
            switch category {
            case "Rent": .housing
            case "Phone bill": .phoneBill
            case "Internet", "Utilities": .utilities
            case "Car insurance": .carInsurance
            case "Gas": .gas
            case "Groceries": .groceries
            case "Car payment", "Car repair", "Public transit": .transportation
            case "Entertainment": .dates
            case "Video games": .videoGames
            case "Bar", "Restaurant", "Takeout": .barsAndRestaurants
            default: .treats
            }
        }

        init(_ day: Int, _ merchant: String, _ category: String, _ cents: Int,
             accountID: UUID = BankAccount.manualID) {
            self.day = day
            self.merchant = merchant
            self.category = category
            self.cents = cents
            self.accountID = accountID
        }
    }

    static var sampleHouseholdPlans: [(start: Date, plan: LegacyPlan)] {
        let calendar = Calendar(identifier: .gregorian)
        let accounts = [LegacyAccount.rosieChecking] + LegacyAccount.rosieAdditionalAccounts
        let plans: [Pocket: Int] = [
            .housing: 220_000, .phoneBill: 5_500, .utilities: 22_000, .carInsurance: 14_500,
            .gas: 5_500, .groceries: 70_000, .transportation: 37_500,
            .dates: 5_000, .treats: 18_000, .videoGames: 6_000, .barsAndRestaurants: 16_000,
            .paychecks: 420_000
        ]
        let bills: [SamplePurchase] = [
            .init(1, "Maple Court Apartments", "Rent", 220_000),
            .init(4, "Community Credit Union", "Car payment", 31_500),
            .init(7, "Evergreen Insurance", "Car insurance", 14_485),
            .init(10, "City Fiber", "Internet", 6_499),
            .init(12, "T-Mobile", "Phone bill", 5_500),
            .init(14, "Metro Transit", "Public transit", 7_800)
        ]
        let memberships: [SamplePurchase] = [
            .init(3, "Neighborhood Fitness", "Gym", 3_900, accountID: BankAccount.rosieCreditCardID),
            .init(11, "Netflix", "Streaming", 1_599, accountID: BankAccount.rosieCreditCardID)
        ]
        let utilitiesAndFuel: [[SamplePurchase]] = [
            [.init(15, "City Power", "Utilities", 13_164), .init(21, "Shell", "Gas", 4_961)],
            [.init(15, "City Power", "Utilities", 11_725), .init(20, "Chevron", "Gas", 5_903)],
            [.init(15, "City Power", "Utilities", 12_108), .init(22, "Shell", "Gas", 5_287)],
            [.init(15, "City Power", "Utilities", 17_642), .init(21, "Shell", "Gas", 6_130)]
        ]
        let groceryAmounts = [
            [15_580, 14_340, 16_925, 16_810, 2_860],
            [14_906, 15_785, 17_291, 16_635, 4_670],
            [15_823, 17_125, 15_297, 17_462, 3_815],
            [17_142, 16_288, 18_176, 17_730, 4_190]
        ]
        let personal: [[SamplePurchase]] = [
            [
                .init(5, "Morning Press", "Coffee", 685), .init(8, "Walgreens", "Pharmacy", 2_180),
                .init(14, "Target", "Household supplies", 5_694), .init(20, "Steam", "Video games", 2_450),
                .init(24, "Neighborhood Barbers", "Haircut", 4_200), .init(28, "Bluebird Bakery", "Bakery", 1_435)
            ],
            [
                .init(5, "Morning Press", "Coffee", 870), .init(9, "Target", "Household supplies", 6_350),
                .init(16, "Nintendo eShop", "Video games", 5_490), .init(21, "Neighborhood Barbers", "Haircut", 4_200),
                .init(22, "Riverside Auto Repair", "Car repair", 25_000, accountID: BankAccount.rosieSavingID),
                .init(25, "Walgreens", "Pharmacy", 2_105)
            ],
            [
                .init(6, "Morning Press", "Coffee", 1_090), .init(9, "Walgreens", "Pharmacy", 2_260),
                .init(13, "Target", "Household supplies", 6_482), .init(19, "Steam", "Video games", 2_895),
                .init(25, "Neighborhood Barbers", "Haircut", 4_200)
            ],
            [
                .init(5, "Walgreens", "Pharmacy", 2_174), .init(7, "Target", "Household supplies", 5_850),
                .init(13, "Nintendo eShop", "Video games", 7_499), .init(18, "Morning Press", "Coffee", 1_325),
                .init(22, "Neighborhood Barbers", "Haircut", 3_250)
            ]
        ]
        let outings: [[SamplePurchase]] = [
            [.init(8, "Little Fern Bistro", "Restaurant", 8_640), .init(15, "Matinee Cinema", "Entertainment", 3_400),
             .init(23, "Juniper Café", "Coffee", 1_240), .init(29, "Juniper Taproom", "Bar", 3_015)],
            [.init(5, "Juniper Café", "Coffee", 1_170), .init(12, "Little Fern Bistro", "Restaurant", 8_480),
             .init(19, "City Art Museum", "Entertainment", 3_800), .init(26, "Night Market", "Takeout", 3_895)],
            [.init(3, "Juniper Café", "Coffee", 1_045), .init(10, "Little Fern Bistro", "Restaurant", 8_995),
             .init(18, "Matinee Cinema", "Entertainment", 3_400), .init(24, "Juniper Taproom", "Bar", 3_690)],
            [.init(6, "Juniper Café", "Coffee", 975), .init(8, "Little Fern Bistro", "Restaurant", 11_280),
             .init(14, "Matinee Cinema", "Entertainment", 3_500), .init(21, "Night Market", "Takeout", 5_275)]
        ]

        return (8...11).enumerated().map { index, month in
            func date(_ day: Int) -> Date {
                householdDate(month: month, day: day)
            }
            let groceries = zip(
                [(2, "Trader Joe’s"), (6, "Safeway"), (12, "Trader Joe’s"), (19, "Safeway"), (22, "Corner Market")],
                groceryAmounts[index]
            ).map { store, cents in SamplePurchase(store.0, store.1, "Groceries", cents) }
            let expenses = bills + utilitiesAndFuel[index] + groceries + memberships + personal[index] + outings[index]
            let purchases = expenses.map { item in
                Purchase(merchant: item.merchant, cents: item.cents, category: item.category,
                         pocket: item.pocket, date: date(item.day), accountID: item.accountID)
            }
            let receipts = [1, 15].map { day in
                IncomeReceipt(pocket: .paychecks, cents: 210_000, date: date(day), accountID: BankAccount.manualID)
            }
            let japan = month == 11 ? 2_500 : 0
            let emergency = month >= emergencyFundStartMonth ? emergencyFundMonthlyCents : 0
            let emergencyOpening = 275_000 + max(0, month - emergencyFundStartMonth) * emergencyFundMonthlyCents
            var monthPlans = plans
            monthPlans[.treats, default: 0] -= emergency
            monthPlans[.barsAndRestaurants, default: 0] -= japan
            monthPlans[.japan] = japan
            monthPlans[.emergency] = emergency
            let plan = LegacyPlan(accounts: accounts, purchases: purchases, receipts: receipts, monthlyPlans: monthPlans,
                                  savings: [.japan: Saving(openingBalance: 117_000, contributed: japan),
                                            .emergency: Saving(openingBalance: emergencyOpening, contributed: emergency)], available: 0)
            return (calendar.startOfDay(for: date(1)), plan)
        }
    }
}
