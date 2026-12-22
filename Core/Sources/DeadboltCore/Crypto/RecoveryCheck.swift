import Foundation

/// The "check your copy" step of onboarding: ask for a few of the 24 recovery words so the owner knows the
/// paper copy is readable. Holds no words and stores nothing; the caller compares what was typed.
public enum RecoveryCheck {
    public static let askCount = 3

    /// Three distinct positions in `0..<count`, ascending and never next to each other, so the words asked for
    /// are spread over the list. `count` must be at least 5.
    public static func indices<G: RandomNumberGenerator>(count: Int = 24, using g: inout G) -> [Int] {
        precondition(count >= 5, "need at least 5 words to pick 3 apart")
        while true {
            let picks = Set((0..<askCount).map { _ in Int.random(in: 0..<count, using: &g) }).sorted()
            guard picks.count == askCount else { continue }
            if zip(picks, picks.dropFirst()).allSatisfy({ $1 - $0 > 1 }) { return picks }
        }
    }

    public static func indices(count: Int = 24) -> [Int] {
        var g = SystemRandomNumberGenerator()
        return indices(count: count, using: &g)
    }

    /// Typed text equals the word, ignoring case and surrounding spaces.
    public static func matches(_ typed: String, expected: String) -> Bool {
        typed.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == expected.lowercased()
    }

    /// Is this (so far) a word on the BIP39 list? Used to say "that isn't a recovery word" while typing.
    public static func isWord(_ typed: String) -> Bool {
        Wordlist.english.contains(typed.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    /// Does any word start with this? Lets the field stay quiet until a typo is certain.
    public static func isPrefix(_ typed: String) -> Bool {
        let t = typed.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return t.isEmpty || Wordlist.english.contains { $0.hasPrefix(t) }
    }
}
