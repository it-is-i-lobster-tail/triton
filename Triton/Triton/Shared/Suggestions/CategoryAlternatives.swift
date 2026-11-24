import Foundation

enum CategoryAlternatives {
    private struct Hierarchy: Decodable {
        struct Family: Decodable {
            let parent: String
            let children: [String]
        }
        let topicParents: [String: String]
        let families: [Family]
    }

    private static let parentsByID: [String: [String]] = {
        guard let url = Bundle.main.url(forResource: "CategoryHierarchy", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let hierarchy = try? JSONDecoder().decode(Hierarchy.self, from: data) else {
            assertionFailure("Missing or unreadable category hierarchy")
            return [:]
        }
        var result: [String: [String]] = [:]
        for family in hierarchy.families {
            for child in family.children {
                result[child, default: []].append(family.parent)
            }
        }
        for (child, topic) in SymbolCatalog.topicsByID {
            if let parent = hierarchy.topicParents[topic] { result[child, default: []].append(parent) }
        }
        return result
    }()

    static func ranked(_ primary: GroundedSuggestion?, choices: [SuggestionChoice], query: String) -> [GroundedSuggestion] {
        guard let primary else { return [] }
        let parents = primary.supportsAlternatives ? parentsByID[primary.id] ?? [] : []
        let text = SuggestionText.folded(query)
        func matches(_ choice: SuggestionChoice) -> Bool {
            text.isEmpty || SuggestionText.folded(choice.name).contains(text)
        }
        var seen: Set<String> = [primary.id]
        var result = matches(primary.choice) ? [primary] : []
        for parent in parents where result.count < 4 && seen.insert(parent).inserted {
            guard let choice = choices.first(where: { $0.id == parent }), matches(choice) else { continue }
            result.append(GroundedSuggestion(choice: choice, reason: "\(choice.name) is a broader category for \(primary.choice.name)."))
        }
        return result
    }

    // Compare variants only when a category adds a qualifier absent from the memo.
    // The broader label is eligible even when the note doesn't distinguish its children.
    struct VariantFamily {
        let parent: SuggestionChoice
        let choices: [SuggestionChoice]

        func supported(_ choice: SuggestionChoice, by note: String) -> SuggestionChoice {
            guard choice.id != parent.id else { return choice }
            let anchors = terms(choice.name).subtracting(terms(parent.name))
            let memo = terms(note)
            if !anchors.isDisjoint(with: memo) { return choice }
            let normalized = " " + SuggestionText.folded(note).split { !$0.isLetter && !$0.isNumber }.joined(separator: " ") + " "
            let namedAlias = choice.aliases.contains {
                let alias = SuggestionText.folded($0).split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
                return !alias.isEmpty && normalized.contains(" " + alias + " ")
            }
            return namedAlias ? choice : parent
        }
    }

    private static func terms(_ text: String) -> Set<Substring> {
        Set(SuggestionText.folded(text).split { !$0.isLetter && !$0.isNumber })
    }

    static func comparableVariants(of id: String, in choices: [SuggestionChoice], note: String) -> VariantFamily? {
        let name = terms(id)
        let memo = terms(note)
        for parent in parentsByID[id] ?? [] {
            let base = terms(parent)
            guard base.isStrictSubset(of: name), name.subtracting(base).isDisjoint(with: memo) else { continue }
            let options = choices.filter { $0.id == parent || (parentsByID[$0.id]?.contains(parent) == true && base.isSubset(of: terms($0.id))) }
            if (3...12).contains(options.count), let broad = options.first(where: { $0.id == parent }) {
                return VariantFamily(parent: broad, choices: options)
            }
        }
        return nil
    }
}
