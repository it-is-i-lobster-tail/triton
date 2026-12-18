import Foundation

func planningMonth(_ period: Date, year: Bool = false) -> String {
    period.formatted(year ? .dateTime.month(.wide).year() : .dateTime.month(.wide))
}

extension GoalRule {
    var summary: String {
        switch self {
        case let .fixed(cents): "\(money(cents)) a month"
        case let .percent(percent): "\(percent)% of what’s left"
        case .remainder: "Whatever’s left"
        }
    }
}

extension FundingStrategy {
    var summary: String {
        switch self {
        case .even: "Evenly, every month"
        case let .window(months): months == 1 ? "When it’s due" : "Over the \(months) months before"
        case let .lastMinute(percent): "\(percent)% the month before, the rest when due"
        case .payWhenDue: "When it’s due"
        }
    }
}

extension CashFlowPlan.GoalOutlook {
    /// Nil for a goal with nothing to report, such as one with no target.
    var statusText: String? {
        let date = deadline.map { planningMonth($0, year: true) } ?? "its date"
        switch status {
        case .open: return nil
        case .reached: return "Reached"
        case let .noDeadline(reaches):
            return reaches.map { "Reaches its target in \(planningMonth($0, year: true))." }
        case .onTrack: return "On track for the end of \(date)."
        case let .catchingUp(monthly): return "Catching up. \(money(monthly)) a month keeps the end of \(date)."
        case let .needsDecision(shortBy): return "Needs a decision. \(money(shortBy)) short by the end of \(date)."
        }
    }

    var needsAttention: Bool {
        switch status {
        case .catchingUp, .needsDecision: true
        default: false
        }
    }
}

extension CashFlowPlan.SetAside {
    var summary: String {
        if isDue {
            return reservedBefore > 0 ? "Due this month. \(money(reservedBefore)) was already set aside." : "Due this month."
        }
        let when = due.map { ", due in \(planningMonth($0))" } ?? ""
        return "\(money(reservedBefore + amount)) of \(money(billAmount)) set aside\(when)"
    }
}
