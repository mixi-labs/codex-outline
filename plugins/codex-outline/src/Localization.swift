import Foundation

enum Language: String {
    case en, zh

    // Locale identifiers can use either BCP 47 or macOS separators.
    init?(tag: String) {
        let parts = tag.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased().replacingOccurrences(of: "_", with: "-")
            .components(separatedBy: "-")
        guard let first = parts.first, parts.dropFirst().allSatisfy({ part in
            (1...8).contains(part.count) && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
        }) else { return nil }
        self.init(rawValue: first)
    }

    static func system(preferences: [String] = Locale.preferredLanguages) -> Language {
        preferences.lazy.compactMap(Language.init(tag:)).first ?? .en
    }

    func text(_ english: String, _ chinese: String) -> String {
        self == .zh ? chinese : english
    }
}

// One MCP session per stdio process. Keep per-request hints out of the
// shared outline cache. The iframe may receive a more specific UI locale.
struct ClientLanguage {
    private var initialTag: String?

    mutating func resolve(method: String, params: [String: Any], system: Language) -> Language {
        let meta = params["_meta"] as? [String: Any]
        let tag = meta?["openai/locale"] as? String ?? meta?["webplus/i18n"] as? String
        if method == "initialize" { initialTag = tag }
        return (tag ?? initialTag).flatMap(Language.init(tag:)) ?? system
    }
}
