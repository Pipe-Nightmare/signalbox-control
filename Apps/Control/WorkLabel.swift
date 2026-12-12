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
// - `lockkeeper <project> <batch-id>`, the gate holding a build-lease place for a batch;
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
    private static let lockkeeper = "lockkeeper"

    var recognised: Bool { parts.first?.role != .whole }
    var isLockkeeper: Bool { text(.tool) == Self.lockkeeper }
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
        if raw.hasPrefix(lockkeeper + " ") {
            let words = raw.components(separatedBy: " ")
            guard words.count == 3, isProject(words[1]), !words[2].isEmpty,
                  !words.dropFirst().contains(where: { $0.contains(where: \.isWhitespace) }) else { return nil }
            return separated([Part(role: .tool, text: lockkeeper), Part(role: .project, text: words[1]),
                              Part(role: .item, text: words[2])])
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
        return separated(parts)
    }

    private static func separated(_ parts: [Part]) -> [Part] {
        Array(parts.map { [$0] }.joined(separator: [Part(role: .separator, text: " ")]))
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

// A place's name read as what it means (S-72). The gate pool's owner names a place `slot-gate-<runner pid>`: a process
// number in a name. Its claim carries that runner (`Claim.runnerPID`), and each queue owner's report names the process ID of
// the runner holding its lock, so where exactly one queue read now has that runner the place is that project's landing
// gate: "Gate · LVLA", the project named as the queue column names it. An exact Lockkeeper key and batch label
// (S-82) takes precedence over the process number. With no such queue, more than one, or no queue
// source read, the project parsed from the holder's label (S-47) stands in, and with none the pool's name and the raw id.
// A numbered place `slot-<n>` reads as its pool's name and n, and an id of no known shape is itself. Nothing here names a
// project the data does not tie to the place, and no project name is translated.
//
// The readable name is added beside the raw id and never replaces it: tiles, selection, history and motion are keyed by
// the raw id, the resting text and the sidebar still give it, and every export keys places by it.
struct SlotName: Equatable {
    /// One merge queue's runner read now: its process ID and the queue's owner.
    struct Runner: Codable, Equatable {
        let pid: Int32
        let owner: String
    }
    /// How the name was arrived at.
    enum Source: String, Equatable { case queue, label, pool, numbered, raw }
    /// The place's id as its owner wrote it.
    let raw: String
    let readable: String
    let source: Source
    /// The runners of the merge queues read now, or nil where the queue source was not read now: then no runner can be
    /// matched, which is not the same as matching none.
    static func runners(_ queues: QueuesContent?) -> [Runner]? {
        guard let queues, queues.mergeState == "observed" else { return nil }
        return queues.merge.compactMap { queue in
            guard queue.state == "observed", !queue.lastKnown, let pid = queue.runnerPID else { return nil }
            return Runner(pid: pid, owner: queue.owner)
        }
    }
    static func isGate(_ id: String) -> Bool { id.range(of: "^slot-gate-[0-9]+$", options: .regularExpression) != nil }
    /// The ordinal of a numbered place, `slot-<n>` with n from 1.
    static func ordinal(_ id: String) -> Int? {
        guard id.range(of: "^slot-[1-9][0-9]*$", options: .regularExpression) != nil else { return nil }
        return Int(id.dropFirst("slot-".count))
    }
    static func gate(_ owner: String, language: String) -> String {
        ResourceText.named("slots.gate", QueuesView.ownerName(owner), language: language)
    }
    static func numbered(_ ordinal: Int, poolID: String, language: String) -> String {
        let format = PreviewStrings.text("slots.numbered", language: language)
        return String(format: format, locale: Locale(identifier: language), ResourceText.pool(poolID, language: language), ordinal)
    }
    /// Both supported build-lease place types as they are named in a batch.
    static func held(_ id: String, owner: String, language: String) -> String {
        if isGate(id) { return gate(owner, language: language) }
        if let ordinal = ordinal(id) { return numbered(ordinal, poolID: "numbered", language: language) }
        return id
    }

    init(_ id: String, in pool: ResourceRowsContent.Pool, language: String = "en") {
        raw = id
        let text = { PreviewStrings.text($0, language: language) }
        let locale = Locale(identifier: language)
        let poolName = ResourceText.pool(pool.id, language: language)
        if Self.isGate(id) {
            let claim = pool.claims.first { $0.id == id }
            let matched = claim?.runnerPID.flatMap { pid in pool.runners?.filter { $0.pid == pid } } ?? []
            if let owner = pool.lockkeeperGateOwners?[id] ?? (matched.count == 1 ? matched.first?.owner : nil) {
                readable = Self.gate(owner, language: language); source = .queue
            } else if let label = claim?.label.map(WorkLabel.init), !label.isLockkeeper,
                      let project = label.project {
                readable = String(format: text("slots.gate"), locale: locale, project); source = .label
            } else {
                readable = String(format: text("slots.pooled"), locale: locale, poolName, id); source = .pool
            }
        } else if pool.poolClass == "numbered", let ordinal = Self.ordinal(id) {
            readable = Self.numbered(ordinal, poolID: pool.id, language: language); source = .numbered
        } else {
            readable = id; source = .raw
        }
    }
    /// True where the name says what the place is for, beyond the row it stands in: a gate tied to its project.
    var namesItsWork: Bool { source == .queue || source == .label }
}
