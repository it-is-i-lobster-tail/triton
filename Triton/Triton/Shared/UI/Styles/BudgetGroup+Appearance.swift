import SwiftUI

extension BudgetGroup {
    var abovePlanColor: Color { self == .savings ? Ink.blue : .red }

    var tint: Color {
        switch self { case .flexible: Ink.violet; case .essentials: Ink.blue; case .savings: Ink.forest; case .income: Ink.clay }
    }
    var wash: Color {
        switch self { case .flexible: Ink.violetWash; case .essentials: Ink.blueWash; case .savings: Ink.active; case .income: Ink.clayWash }
    }
    var colorName: String {
        switch self { case .essentials: "Harbor blue"; case .flexible: "Soft violet"; case .savings: "Sea glass"; case .income: "Warm clay" }
    }

}
