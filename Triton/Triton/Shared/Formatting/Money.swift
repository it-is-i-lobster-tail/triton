import Foundation

func money(_ cents: Int) -> String {
    formatMoney(Decimal(cents) / 100, fractionLength: cents.isMultiple(of: 100) ? 0 : 2)
}

func money(_ cents: Decimal) -> String {
    var dollars = cents / 100
    var wholeDollars = Decimal()
    NSDecimalRound(&wholeDollars, &dollars, 0, .down)
    return formatMoney(dollars, fractionLength: dollars == wholeDollars ? 0 : 2)
}

private func formatMoney(_ dollars: Decimal, fractionLength: Int) -> String {
    dollars.formatted(.currency(code: "USD").locale(Locale(identifier: "en_US"))
        .precision(.fractionLength(fractionLength)))
}

func parseCents(_ raw: String) -> Int? {
    let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard value.range(of: #"^[0-9]{1,9}(\.[0-9]{1,2})?$"#, options: .regularExpression) != nil,
          let decimal = Decimal(string: value, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
    return NSDecimalNumber(decimal: decimal * 100).intValue
}

func editAmount(_ cents: Int) -> String {
    String(format: "%.2f", Double(cents) / 100)
}
