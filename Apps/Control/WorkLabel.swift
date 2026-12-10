import Foundation

// A holder's label read as project, work item and kind (S-47). Labels are free text written by tooling, so the reading is
// total and conservative: it splits only the shapes below and gives anything else back whole, as one part. It never takes
// a project from a substring, never drops a character, and never runs, opens or resolves anything a label says.
//
// The shapes it reads:
// - `<tool> <project>`, then at most one work item, any flags and at most one parenthesised qualifier, in that order, for
//   the tools in `tools` (`verify-app.sh orchard-ios S-12`, `verify-app.sh lantern-mac (render)`,
//   `verify-app.sh harbour-ios --ui`, `verify-app.sh orchard-ios --device bench-ipad`, `sim-gesture orchard`); a flag may
//   carry one value word;
// - `canary:<item>`, a canary run of one branch (`canary:slice/s07-tide-table`), which names no project.
// Words are parted by exactly one space. A project is a repository's name: letters, digits, `.`, `_` and `-`, starting with
// a letter or a digit. A work item is an ID such as `S-12` or `SL-012`, kept as written. The kind is the parenthesised
// qualifier where there is one and otherwise the tool with its flags. No part is translated: each is the tooling's own text.
struct WorkLabel: Equatable {
    enum Role: String, Equatable { case whole, tool, project, item, flag, qualifier, separator }
    struct Part: Equatable {
        let role: Role
        let text: String
    }
    /// The label as its source wrote it.
    let raw: String
    /// The label in order. Their texts joined with nothing between them are `raw`, character for character.
    let parts: [Part]

    /// Tools whose labels name a project next. Another tool's label is shown whole until it is added here.
    static let tools: Set<String> = ["verify-app.sh", "sim-gesture", "review-simulator"]
    /// A run of the canary, named by the branch it runs.
    static let canaryPrefix = "canary:"

    var recognised: Bool { parts.first?.role != .whole }
    var project: String? { text(.project) }
    var item: String? { text(.item) }
    /// The qualifier without its brackets, or the tool and its flags.
    var kind: String? {
        if let qualifier = text(.qualifier) { return String(qualifier.dropFirst().dropLast()) }
        let words = parts.filter { $0.role == .tool || $0.role == .flag }.map(\.text)
        return words.isEmpty ? nil : words.joined(separator: " ")
    }
    /// What a tile's first line says: the project, or the work item where none is named, or the whole label.
    var heading: String { project ?? item ?? raw }
    /// What stands beneath the heading: the item where the project heads, then the kind. Empty for a label read whole.
    var beneath: [String] {
        guard recognised else { return [] }
        return [project == nil ? nil : item, kind].compactMap { $0 }
    }
    /// The parts that mean something, in reading order: project, item and kind, or the whole label.
    var title: String { recognised ? ([heading] + beneath).joined(separator: " · ") : raw }

    init(_ raw: String) {
        self.raw = raw
        parts = Self.read(raw) ?? [Part(role: .whole, text: raw)]
    }

    private func text(_ role: Role) -> String? { parts.first { $0.role == role }?.text }

    private static func read(_ raw: String) -> [Part]? {
        if raw.hasPrefix(canaryPrefix) {
            let item = String(raw.dropFirst(canaryPrefix.count))
            guard isBranch(item) else { return nil }
            return [Part(role: .tool, text: "canary"), Part(role: .separator, text: ":"), Part(role: .item, text: item)]
        }
        // A qualifier is the label's last words and may hold spaces of its own; it is taken off first.
        var head = raw, qualifier: String?
        if raw.hasSuffix(")"), let open = raw.lastIndex(of: "(") {
            let candidate = String(raw[open...])
            guard isQualifier(candidate), open > raw.startIndex, raw[raw.index(before: open)] == " " else { return nil }
            qualifier = candidate
            head = String(raw[..<raw.index(before: open)])
        }
        let words = head.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        guard words.count >= 2, tools.contains(words[0]), isProject(words[1]) else { return nil }
        var parts = [Part(role: .tool, text: words[0]), Part(role: .project, text: words[1])]
        var rest = words.dropFirst(2)
        if let next = rest.first, isItem(next) {
            parts.append(Part(role: .item, text: next))
            rest = rest.dropFirst()
        }
        // A flag may carry one value, as `--device bench-ipad` does; both are the flag's words.
        var afterFlag = false
        for word in rest {
            if isFlag(word) {
                afterFlag = true
            } else if afterFlag, isProject(word) {
                afterFlag = false
            } else {
                return nil
            }
            parts.append(Part(role: .flag, text: word))
        }
        if let qualifier { parts.append(Part(role: .qualifier, text: qualifier)) }
        // Exactly one space between words: an empty word is two spaces together, which no shape has.
        return Array(parts.map { [$0] }.joined(separator: [Part(role: .separator, text: " ")]))
    }

    private static func matches(_ text: String, _ pattern: String) -> Bool {
        text.range(of: "^" + pattern + "$", options: .regularExpression) != nil
    }
    static func isProject(_ word: String) -> Bool { matches(word, "[A-Za-z0-9][A-Za-z0-9._-]*") }
    static func isItem(_ word: String) -> Bool { matches(word, "[A-Z][A-Z0-9]*-[0-9]+") }
    static func isFlag(_ word: String) -> Bool { matches(word, "--[a-z0-9][a-z0-9-]*") }
    static func isQualifier(_ text: String) -> Bool { matches(text, "\\([a-z0-9][a-z0-9 -]*[a-z0-9]\\)|\\([a-z0-9]\\)") }
    static func isBranch(_ text: String) -> Bool { matches(text, "[A-Za-z0-9][A-Za-z0-9._-]*(/[A-Za-z0-9][A-Za-z0-9._-]*)*") }
}
