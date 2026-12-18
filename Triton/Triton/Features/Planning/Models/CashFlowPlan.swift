import Foundation

/// When the money for a bill that doesn't come every month gets set aside.
enum FundingStrategy: Equatable {
    /// The same amount every month of the cycle.
    case even
    /// Even amounts in the last `months` months, the due month included.
    case window(months: Int)
    /// A share the month before, and the rest in the month it is due.
    case lastMinute(percentBefore: Int)
    /// Nothing ahead of time.
    case payWhenDue

    /// How many months this strategy spreads one payment over.
    var width: Int? {
        switch self {
        case .even: nil
        case let .window(months): months
        case .lastMinute: 2
        case .payWhenDue: 1
        }
    }
}

/// How a savings goal takes its share of what is left after bills and the free money floor.
enum GoalRule: Equatable {
    case fixed(Int)
    /// A whole percent of what the goals above it left.
    case percent(Int)
    case remainder
}

/// One bill's set-aside schedule, counted in months from the first month of the plan.
struct BillFunding: Equatable {
    var amount: Int
    /// Months until the next payment. Zero is the plan's first month.
    var firstDue: Int
    var repeatMonths: Int?
    var strategy: FundingStrategy
    /// Already set aside toward the next payment when the plan starts.
    var reserved = 0

    private struct Occurrence {
        let due: Int
        let start: Int
        let total: Int
        let isFirst: Bool
    }

    /// The payment that month `index` is saving for, or paying.
    private func occurrence(for index: Int) -> Occurrence? {
        guard index >= 0, amount > 0, firstDue >= 0 else { return nil }
        if index <= firstDue {
            return Occurrence(due: firstDue, start: 0, total: max(0, amount - reserved), isFirst: true)
        }
        guard let every = repeatMonths, every > 0 else { return nil }
        let cycle = (index - firstDue + every - 1) / every
        let due = firstDue + cycle * every
        return Occurrence(due: due, start: due - every + 1, total: amount, isFirst: false)
    }

    func isDue(in index: Int) -> Bool { occurrence(for: index)?.due == index }

    /// The month of the payment that month `index` leads up to.
    func dueIndex(for index: Int) -> Int? { occurrence(for: index)?.due }

    func setAside(in index: Int) -> Int {
        guard let payment = occurrence(for: index) else { return 0 }
        let due = payment.due
        switch strategy {
        case .payWhenDue:
            return index == due ? payment.total : 0
        case let .lastMinute(percentBefore):
            guard due - 1 >= payment.start else { return index == due ? payment.total : 0 }
            let share = amount * min(100, max(0, percentBefore)) / 100
            let before = min(payment.total, max(0, share - (payment.isFirst ? reserved : 0)))
            if index == due - 1 { return before }
            return index == due ? payment.total - before : 0
        case .even, .window:
            let width = strategy.width ?? Int.max
            let start = width >= due - payment.start + 1 ? payment.start : due - max(1, width) + 1
            guard index >= start else { return 0 }
            let count = due - start + 1
            let base = payment.total / count
            // The due month absorbs the cents that don't divide evenly.
            return index == due ? payment.total - base * (count - 1) : base
        }
    }

    /// What has been set aside toward the coming payment before month `index`.
    func reserved(before index: Int) -> Int {
        guard let payment = occurrence(for: index) else { return 0 }
        let earlier = payment.start < index ? (payment.start..<index).reduce(0) { $0 + setAside(in: $1) } : 0
        return earlier + (payment.isFirst ? min(reserved, amount) : 0)
    }
}

/// The plan for every coming month, from one ordered pass over the money: monthly bills,
/// set-asides for bigger bills, the free money floor, then savings goals by priority.
struct CashFlowPlan {
    struct MonthInput: Equatable {
        var period: Date
        var income: Int
        /// Bills that come every month.
        var bills: Int
        /// Everyday budgets that are spent out of free money.
        var everyday = 0
        var isEstimate = false
    }

    struct BillInput: Equatable {
        var pocket: Pocket
        var funding: BillFunding
    }

    struct GoalInput: Equatable {
        var pocket: Pocket
        var rule: GoalRule
        /// Saved at the start of the plan's first month.
        var saved: Int
        /// Already set aside during the first month.
        var contributed = 0
        var target: Int?
        /// The last month that counts toward the target, in months from the first month.
        var deadline: Int?
    }

    struct Input: Equatable {
        var months: [MonthInput]
        var bills: [BillInput] = []
        /// In priority order.
        var goals: [GoalInput] = []
        var floor = 0
    }

    struct SetAside: Identifiable, Equatable {
        let pocket: Pocket
        let amount: Int
        let reservedBefore: Int
        let billAmount: Int
        let due: Date?
        let isDue: Bool
        let strategy: FundingStrategy

        var id: Pocket { pocket }
    }

    struct Allocation: Identifiable, Equatable {
        let pocket: Pocket
        let rule: GoalRule
        /// What the rule asks for this month.
        let asked: Int
        let given: Int
        /// What was left when the waterfall reached this goal.
        let available: Int
        let savedAfter: Int

        var id: Pocket { pocket }
        var isShort: Bool { given < asked }
    }

    struct Month: Identifiable, Equatable {
        let period: Date
        let isEstimate: Bool
        let income: Int
        let bills: Int
        let setAsides: [SetAside]
        let floor: Int
        let floorHeld: Int
        let allocations: [Allocation]
        /// Left after every goal took its share.
        let unclaimed: Int
        let everyday: Int

        var id: Date { period }
        var setAsideTotal: Int { setAsides.reduce(0) { $0 + $1.amount } }
        var goalTotal: Int { allocations.reduce(0) { $0 + $1.given } }
        var freeMoney: Int { floorHeld + unclaimed }
        var floorShortfall: Int { floor - floorHeld }
        /// Bills and set-asides beyond the month's income.
        var billShortfall: Int { max(0, bills + setAsideTotal - income) }
        var shortGoals: [Allocation] { allocations.filter(\.isShort) }
        var isTight: Bool { floorShortfall > 0 || !shortGoals.isEmpty }
    }

    enum GoalStatus: Equatable {
        /// No target, so nothing to be behind on.
        case open
        case reached
        /// A target with no date. `reaches` is nil when the plan doesn't get there.
        case noDeadline(reaches: Date?)
        case onTrack(reaches: Date)
        /// The date still holds if the goal gets this much each month.
        case catchingUp(monthly: Int)
        /// The date can't be met under the current rules.
        case needsDecision(shortBy: Int)
    }

    struct GoalOutlook: Identifiable, Equatable {
        let pocket: Pocket
        let rule: GoalRule
        let saved: Int
        let target: Int?
        let deadline: Date?
        let status: GoalStatus

        var id: Pocket { pocket }
    }

    /// A wider funding window that keeps a month above the floor.
    struct Suggestion: Identifiable, Equatable {
        let pocket: Pocket
        let month: Date
        let strategy: FundingStrategy

        var id: Pocket { pocket }
    }

    let input: Input
    let months: [Month]
    let goals: [GoalOutlook]
    let suggestions: [Suggestion]

    init(_ input: Input) {
        self.input = input
        let months = Self.project(input)
        self.months = months
        goals = Self.outlooks(input, months: months)
        suggestions = Self.suggestions(input, months: months)
    }

    func month(_ period: Date) -> Month? { months.first { $0.period == period } }
    func outlook(for pocket: Pocket) -> GoalOutlook? { goals.first { $0.pocket == pocket } }

    static func project(_ input: Input) -> [Month] {
        var saved = Dictionary(input.goals.map { ($0.pocket, $0.saved) }) { first, _ in first }
        return input.months.enumerated().map { index, month in
            let setAsides = input.bills.compactMap { bill -> SetAside? in
                let amount = bill.funding.setAside(in: index)
                let isDue = bill.funding.isDue(in: index)
                guard amount > 0 || isDue else { return nil }
                let due = bill.funding.dueIndex(for: index).flatMap { $0 < input.months.count ? input.months[$0].period : nil }
                return SetAside(pocket: bill.pocket, amount: amount,
                                reservedBefore: bill.funding.reserved(before: index),
                                billAmount: bill.funding.amount, due: due, isDue: isDue,
                                strategy: bill.funding.strategy)
            }
            let afterBills = month.income - month.bills - setAsides.reduce(0) { $0 + $1.amount }
            let floorHeld = min(max(0, input.floor), max(0, afterBills))
            var left = max(0, afterBills - floorHeld)
            let allocations = input.goals.map { goal -> Allocation in
                let balance = saved[goal.pocket] ?? 0
                let room = goal.target.map { max(0, $0 - balance) } ?? Int.max
                let wanted: Int
                switch goal.rule {
                case let .fixed(cents): wanted = max(0, cents)
                case let .percent(percent): wanted = left * min(100, max(0, percent)) / 100
                case .remainder: wanted = left
                }
                let asked = min(wanted, room)
                let given = min(asked, left)
                // Money already set aside this month counts, even when it is more than the rule gives.
                let added = index == 0 ? max(given, goal.contributed) : given
                let allocation = Allocation(pocket: goal.pocket, rule: goal.rule, asked: asked, given: given,
                                            available: left, savedAfter: balance + added)
                saved[goal.pocket] = balance + added
                left -= given
                return allocation
            }
            return Month(period: month.period, isEstimate: month.isEstimate, income: month.income, bills: month.bills,
                         setAsides: setAsides, floor: max(0, input.floor), floorHeld: floorHeld,
                         allocations: allocations, unclaimed: left, everyday: month.everyday)
        }
    }

    private static func outlooks(_ input: Input, months: [Month]) -> [GoalOutlook] {
        input.goals.map { goal in
            let lines = months.compactMap { month in month.allocations.first { $0.pocket == goal.pocket } }
            let deadline = goal.deadline.flatMap { $0 >= 0 && $0 < months.count ? months[$0].period : nil }
            func outlook(_ status: GoalStatus) -> GoalOutlook {
                GoalOutlook(pocket: goal.pocket, rule: goal.rule, saved: goal.saved + goal.contributed,
                            target: goal.target, deadline: deadline, status: status)
            }
            guard let target = goal.target else { return outlook(.open) }
            if goal.saved + goal.contributed >= target { return outlook(.reached) }
            let reachedIndex = lines.firstIndex { $0.savedAfter >= target }
            guard let last = goal.deadline else {
                return outlook(.noDeadline(reaches: reachedIndex.map { months[$0].period }))
            }
            if let reachedIndex, reachedIndex <= last { return outlook(.onTrack(reaches: months[reachedIndex].period)) }
            let needed = target - goal.saved
            guard last >= 0 else { return outlook(.needsDecision(shortBy: target - goal.saved - goal.contributed)) }
            // What the goal could take each month without touching bills, the floor or the goals above it.
            let capacity = lines.prefix(last + 1).enumerated().map { index, line in
                index == 0 ? max(line.available, goal.contributed) : line.available
            }
            let reachable = capacity.reduce(0, +)
            guard reachable >= needed else { return outlook(.needsDecision(shortBy: needed - reachable)) }
            var low = 0, high = needed
            while low < high {
                let middle = (low + high) / 2
                if capacity.reduce(0, { $0 + min($1, middle) }) >= needed { high = middle } else { low = middle + 1 }
            }
            return outlook(.catchingUp(monthly: low))
        }
    }

    /// For each bill whose set-aside lands in a month below the floor, the narrowest wider window that fixes it.
    private static func suggestions(_ input: Input, months: [Month]) -> [Suggestion] {
        func gap(_ month: Month) -> Int { month.floorShortfall + month.billShortfall }
        var found: [Suggestion] = []
        for (position, bill) in input.bills.enumerated() {
            guard let width = bill.funding.strategy.width,
                  let index = months.firstIndex(where: { month in
                      gap(month) > 0 && month.setAsides.contains { $0.pocket == bill.pocket && $0.amount > 0 }
                  }),
                  let due = bill.funding.dueIndex(for: index) else { continue }
            let widest = min(due + 1, bill.funding.repeatMonths ?? due + 1)
            guard width < widest else { continue }
            for candidate in (width + 1)...widest {
                var trial = input
                trial.bills[position].funding.strategy = .window(months: candidate)
                let result = project(trial)
                let noWorse = zip(result, months).allSatisfy { gap($0) <= gap($1) }
                if noWorse, gap(result[index]) == 0 {
                    found.append(Suggestion(pocket: bill.pocket, month: months[index].period,
                                            strategy: .window(months: candidate)))
                    break
                }
            }
        }
        return found
    }
}
