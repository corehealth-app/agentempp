import Foundation

/// Display-only cleanup of names the server sends for levels and medals.
///
/// "MPP" is the name of the calculation method, not of the product, and the
/// app never shows it (CLAUDE.md; Eduardo, 22/12). The server keeps its
/// names ("Elite MPP", "Lenda MPP"...); the app drops the token when it
/// draws them. Nothing here is stored or sent back.
enum ProgressDisplayName {
    private static let hiddenToken = "MPP"

    /// The name without "MPP": a standalone token ("Iniciante MPP",
    /// "MPP Avançado") is removed with its surrounding space, and any other
    /// occurrence glued to a word is removed too, so the result never
    /// contains it in any letter case. Returns an empty string when nothing
    /// else remains; callers decide not to draw it.
    static func withoutMethodName(_ name: String) -> String {
        let tokens = name
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
            .filter { token in
                let letters = token.filter(\.isLetter)
                return letters.caseInsensitiveCompare(hiddenToken) != .orderedSame
            }
        var cleaned = tokens.joined(separator: " ")
        while let range = cleaned.range(of: hiddenToken, options: .caseInsensitive) {
            cleaned.removeSubrange(range)
        }
        let separators = CharacterSet.whitespacesAndNewlines
            .union(CharacterSet(charactersIn: "-–—·:|/"))
        return cleaned
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
            .trimmingCharacters(in: separators)
    }
}
