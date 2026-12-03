import Foundation

enum JamInvite {
    static let origin = "https://bitchord.kushagrasingh.in"
    static let codeLength = 6

    static func parse(_ value: String?) -> String? {
        guard let text = value?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        let prefix = "\(origin)/invite/"
        guard text.lowercased().hasPrefix(prefix.lowercased()) else { return nil }
        let rest = String(text.dropFirst(prefix.count))
        let code = rest.split(separator: "?").first.map(String.init)?
            .split(separator: "#").first.map(String.init) ?? ""
        guard code.count == codeLength, code.allSatisfy({ $0.isLetter || $0.isNumber }) else {
            return nil
        }
        return code.uppercased()
    }

    static func url(code: String) -> String {
        "\(origin)/invite/\(code.uppercased())"
    }
}
