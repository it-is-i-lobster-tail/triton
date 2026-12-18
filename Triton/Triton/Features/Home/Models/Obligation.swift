import Foundation

/// Cash that has to be there by a date. A bill and a savings goal are the same
/// problem, so the home screen lists them together.
struct Obligation: Identifiable, Equatable {
    enum Kind: Equatable {
        case bill, goal
    }

    let pocket: Pocket
    let period: Date
    let kind: Kind
    let amount: Int
    let covered: Int
    let due: Date
    /// The due date comes from the day this bill was last paid, not from the end of the month.
    let followsUsualDay: Bool
    /// The month has no plan yet, so the amount repeats the latest plan.
    let isEstimate: Bool

    var id: String { "\(pocket.rawValue)-\(period.timeIntervalSinceReferenceDate)" }
    var remaining: Int { max(0, amount - covered) }
    var isCovered: Bool { remaining == 0 }
}
