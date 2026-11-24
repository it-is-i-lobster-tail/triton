import Foundation

enum MonthRollover: Equatable {
    case unavailable
    case confirmed(Decimal)
    case tentative(Decimal, previousMonth: Date, needsReview: Bool)

    var confirmedAmount: Decimal? {
        if case let .confirmed(amount) = self { return amount }
        return nil
    }

    var amount: Decimal? {
        switch self {
        case .unavailable: nil
        case let .confirmed(amount), let .tentative(amount, _, _): amount
        }
    }

    var displayValue: String {
        switch self {
        case .unavailable: "Unavailable"
        case let .confirmed(amount): "\(money(amount)) · Confirmed"
        case let .tentative(amount, _, _): "\(money(amount)) · Tentative"
        }
    }

    var tentativeStatus: String? {
        guard case let .tentative(_, previousMonth, needsReview) = self else { return nil }
        let month = previousMonth.formatted(.dateTime.month(.wide))
        return needsReview ? "\(month) needs review." : "\(month) hasn’t closed."
    }

    var tentativeExplanation: String? {
        tentativeStatus.map { "\($0) This estimate is excluded from available funds." }
    }
}
