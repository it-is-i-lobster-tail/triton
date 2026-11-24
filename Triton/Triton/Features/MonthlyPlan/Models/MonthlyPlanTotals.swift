struct MonthlyPlanTotals {
    struct Amounts: Equatable, Codable {
        var planned = 0
        var actual = 0

        mutating func add(_ amounts: Self) {
            planned += amounts.planned
            actual += amounts.actual
        }
    }

    private(set) var pockets: [Pocket: Amounts] = [:]
    private(set) var groups: [BudgetGroup: Amounts] = [:]
    private(set) var total = Amounts()
    private(set) var allowance: Int

    init(month: BudgetMonth, groups displayed: [BudgetGroup]) {
        allowance = month.available
        for envelope in month.envelopes {
            let group = envelope.pocket.group
            if group != .income { allowance += envelope.planned }
            guard displayed.contains(group) else { continue }
            let amounts = Amounts(planned: envelope.planned, actual: envelope.progress)
            pockets[envelope.pocket] = amounts
            groups[group, default: Amounts()].add(amounts)
            total.add(amounts)
        }
    }
}
