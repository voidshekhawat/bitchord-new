import Foundation

enum LocaleTags {
    static let zhHant = "zh-Hant"
    static let zhHans = "zh-Hans"
    static let zhTwWire = "zh-TW"
    static let zhCnWire = "zh-CN"

    static func normalizeAppTag(_ raw: String?) -> String {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "_", with: "-"),
              !trimmed.isEmpty else { return "en" }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("zh") {
            if lower.contains("hant") || lower.contains("tw") || lower.contains("hk") || lower.contains("mo") {
                return zhHant
            }
            return zhHans
        }
        let base = lower.split(separator: "-").first.map(String.init) ?? "en"
        switch base {
        case "iw": return "he"
        case "in": return "id"
        case "ji": return "yi"
        default: return base.isEmpty ? "en" : base
        }
    }

    static func systemTag() -> String {
        normalizeAppTag(Locale.preferredLanguages.first ?? Locale.current.identifier)
    }

    static func ytHl(_ appTag: String) -> String {
        switch normalizeAppTag(appTag) {
        case zhHant: return zhTwWire
        case zhHans: return zhCnWire
        case let norm: return String(norm.split(separator: "-").first ?? "en")
        }
    }

    static func ytGl(_ appTag: String) -> String {
        switch normalizeAppTag(appTag) {
        case zhHant: return "TW"
        case zhHans: return "SG"
        default: return "US"
        }
    }

    static func acceptLanguage(_ appTag: String) -> String {
        switch normalizeAppTag(appTag) {
        case zhHant: return "zh-TW,zh-Hant;q=0.9,zh;q=0.8,en-US;q=0.7,en;q=0.6"
        case zhHans: return "zh-CN,zh-Hans;q=0.9,zh;q=0.8,en-US;q=0.7,en;q=0.6"
        case "en": return "en-US,en;q=0.9"
        case let base: return "\(base),en-US;q=0.8,en;q=0.7"
        }
    }
}
