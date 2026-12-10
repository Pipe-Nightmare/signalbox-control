import Foundation
import SignalboxCore
import Testing
@testable import SignalboxControl
// A lease label reads as project, slice and kind (S-47): `WorkLabel` splits the shapes it knows and gives anything else back
// whole, losing no character either way. A tile is headed by the project with the item and kind beneath; an unlinked job in
// the inspector is titled by its label and still marked unlinked. Read on the composed text, not on pixels.
private let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
private let languages = ["en", "es", "de", "fr", "ja"]
private func fixture(_ name: String) throws -> Data { try Data(contentsOf: repository.appendingPathComponent("Tests/Fixtures/" + name)) }
private func pools(_ name: String) throws -> ResourceRowsContent {
    ResourceRowsContent(try PoolReport.decode(try fixture(name)), failure: nil, ageSeconds: nil)
}
/// Every label a fixture holds, as its source wrote it.
private func fixtureLabels() throws -> [String] {
    var labels: [String] = []
    for name in ["pools-full.json", "pools-partial.json", "devices-mixed.json", "devices-blocked.json", "queues-mixed.json", "studio-full.json"] {
        let text = String(decoding: try fixture(name), as: UTF8.self)
        let pattern = try NSRegularExpression(pattern: #""label"\s*:\s*"((?:[^"\\]|\\.)*)""#)
        for match in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range(at: 1), in: text) else { continue }
            labels.append(try JSONDecoder().decode(String.self, from: Data(("\"" + text[range] + "\"").utf8)))
        }
    }
    return labels
}
private func held(_ id: String, _ label: String, age: Int = 540, confirmed: Bool = true) -> ResourceRowsContent.Claim {
    ResourceRowsContent.Claim(id: id, lease: confirmed ? "occupied" : "unknown", label: label, liveness: confirmed ? "live" : "absent", ageSeconds: age,
                              workload: nil, reason: nil, exclusive: false, processID: nil, runnerPID: nil)
}
private func pool(_ claims: [ResourceRowsContent.Claim]) -> ResourceRowsContent.Pool {
    ResourceRowsContent.Pool(id: "numbered", poolClass: "numbered", claimKind: "physical", owner: "build-lease", state: "available",
                             capacity: claims.count + 1, capacityOrigin: "configuration", held: claims.count, unknown: 0, free: 1, claims: claims,
                             slots: claims.map(\.id), members: [], waitsRecorded: true, waiting: 0)
}
/// One inspector row of a provenance, with a lease label or none.
private func row(_ provenance: String, label: String?, detail: String? = nil, repository: String? = nil) -> JobInspectorContent.Row {
    JobInspectorContent.Row(id: "row", host: "aaaaaaaa", provenance: provenance, provenanceDetail: detail, sourceRevision: nil, repository: repository,
                            runID: nil, branch: nil, submittedCommit: nil, candidateCommit: nil, candidateTree: nil, stage: nil, leaseLabel: label,
                            heldSlots: ["numbered:slot-1"], members: [], itemCount: 0, isLastKnown: false)
}

@Suite @MainActor struct WorkLabelTests {
    @Test func eachShapeParsesToItsPartsAndAnUnrecognisedLabelComesBackWhole() throws {
        // (label, project, item, kind): nil project, item and kind is a label read whole.
        let shapes: [(String, String?, String?, String?)] = [
            ("verify-app.sh orchard-ios S-12", "orchard-ios", "S-12", "verify-app.sh"),
            ("verify-app.sh lantern-mac (render)", "lantern-mac", nil, "render"),
            ("verify-app.sh harbour-ios (simulator reserved)", "harbour-ios", nil, "simulator reserved"),
            ("verify-app.sh harbour-ios --ui", "harbour-ios", nil, "verify-app.sh --ui"),
            ("verify-app.sh orchard-ios --device bench-ipad", "orchard-ios", nil, "verify-app.sh --device bench-ipad"),
            ("verify-app.sh orchard-ios SL-012 --ui (render)", "orchard-ios", "SL-012", "render"),
            ("canary:slice/s07-tide-table", nil, "slice/s07-tide-table", "canary"),
            ("sim-gesture orchard", "orchard", nil, "sim-gesture"),
            ("review-simulator lantern", "lantern", nil, "review-simulator"),
            ("verify-app.sh orchard-merge-queue-runner", "orchard-merge-queue-runner", nil, "verify-app.sh"),
            // Read whole: no tool it knows, a tool with nothing after it, or words after the project it cannot place.
            ("coverage sweep", nil, nil, nil), ("S-140", nil, nil, nil), ("Signalbox preview", nil, nil, nil),
            ("verify-app.sh", nil, nil, nil), ("verify-app.sh orchard-ios S-12 extra", nil, nil, nil),
            ("verify-app.sh orchard-ios s-12", nil, nil, nil), ("verify-app.sh  orchard-ios", nil, nil, nil),
            ("verify-app.sh orchard-ios ", nil, nil, nil), ("verify-app.sh orchard-ios (Render)", nil, nil, nil),
            ("verify-app.sh orchard-ios(render)", nil, nil, nil), ("canary:", nil, nil, nil), ("canary:a//b", nil, nil, nil),
            ("Verify-app.sh orchard-ios S-12", nil, nil, nil), ("", nil, nil, nil),
        ]
        for (raw, project, item, kind) in shapes {
            let label = WorkLabel(raw)
            #expect(label.project == project && label.item == item && label.kind == kind, Comment(rawValue: raw))
            #expect(label.recognised == (kind != nil), Comment(rawValue: raw))
            if !label.recognised {
                #expect(label.parts == [WorkLabel.Part(role: .whole, text: raw)] && label.heading == raw && label.beneath.isEmpty && label.title == raw)
            }
        }
        // What a tile and a title say: the project first, then item and kind; with no project, the item heads.
        let s12 = WorkLabel("verify-app.sh orchard-ios S-12")
        #expect(s12.heading == "orchard-ios" && s12.beneath == ["S-12", "verify-app.sh"] && s12.title == "orchard-ios · S-12 · verify-app.sh")
        let canary = WorkLabel("canary:slice/s07-tide-table")
        #expect(canary.heading == "slice/s07-tide-table" && canary.beneath == ["canary"] && canary.title == "slice/s07-tide-table · canary")
        #expect(s12.parts.map(\.role) == [.tool, .separator, .project, .separator, .item])
        // The fixtures' labels: every one either parses or is whole, and none of the shapes the brief names is whole by accident.
        let labels = try fixtureLabels()
        #expect(labels.count > 20)
        for raw in ["verify-app.sh orchard-ios S-12", "verify-app.sh lantern-mac (render)", "verify-app.sh harbour-ios (simulator reserved)",
                    "verify-app.sh harbour-ios --ui", "canary:slice/s07-tide-table", "coverage sweep", "sim-gesture orchard"] {
            #expect(labels.contains(raw), Comment(rawValue: raw))
        }
    }

    @Test func joiningThePartsLosesNoCharacterOfTheOriginal() throws {
        var labels = try fixtureLabels()
        labels += ["verify-app.sh orchard-ios SL-012 --ui (render)", "canary:", "verify-app.sh  orchard-ios", "  ", "verify-app.sh orchard-ios\tS-12",
                   "verify-app.sh orchard-ios S-12\n", "verify-app.sh é-ios S-12", "verify-app.sh 果樹園 S-12", "verify-app.sh orchard (a (b))"]
        // And a spread of labels made from the pieces a label is written in, in every order.
        let pieces = ["verify-app.sh", "sim-gesture", "canary:", "orchard-ios", "S-12", "--ui", "(render)", "(", ")", " ", "  ", "/", "x"]
        var seed: UInt64 = 47
        func next() -> Int { seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407; return Int(seed >> 33) }
        for _ in 0..<2_000 { labels.append((0..<(1 + next() % 6)).map { _ in pieces[next() % pieces.count] }.joined()) }
        for raw in labels {
            let label = WorkLabel(raw)
            #expect(label.parts.map(\.text).joined() == raw, Comment(rawValue: raw))
            #expect(label.raw == raw && label.parts.allSatisfy { !$0.text.isEmpty || raw.isEmpty }, Comment(rawValue: raw))
            // Every meaningful part comes from the label as written; a project is one of its words, never a piece of one.
            for part in label.parts where part.role == .project { #expect(raw.split(separator: " ").map(String.init).contains(part.text)) }
        }
    }

    @Test func aLabelHoldingAPathAQuoteOrAShellMetacharacterIsShownVerbatim() throws {
        let hostile = ["verify-app.sh /Users/greg/orchard S-12", "verify-app.sh orchard-ios \"S-12\"", "verify-app.sh 'orchard' S-12",
                       "verify-app.sh orchard-ios; rm -rf ~", "verify-app.sh $(whoami) S-12", "verify-app.sh orchard-ios `id`",
                       "verify-app.sh orchard|ios", "verify-app.sh orchard-ios && open /Applications", "verify-app.sh ~/orchard S-12",
                       "file:///etc/passwd", "[orchard](https://example.com)", "**orchard** S-12", "verify-app.sh orchard-ios > /tmp/x"]
        for raw in hostile {
            let label = WorkLabel(raw)
            // None of these is a shape: each is the label whole, so a tile, a title and what is spoken carry it exactly.
            #expect(!label.recognised && label.title == raw, Comment(rawValue: raw))
            let tile = SlotTile.contents(pool([held("slot-1", raw)]))[0]
            #expect(tile.title == raw && tile.status == "9 min" && tile.spoken == "slot-1, \(raw), 9 min", Comment(rawValue: raw))
            #expect(SlotTile.help(ResourceRowsContent.Place(id: "slot-1", state: .held), in: pool([held("slot-1", raw)])).contains(raw))
            #expect(JobRowView.title(row("unlinked", label: raw)) == raw && JobRowView.rawLine(row("unlinked", label: raw)) == nil)
        }
        // A label is a value: reading one runs nothing and touches no file, so a label naming a file that does not exist leaves it absent.
        let absent = FileManager.default.temporaryDirectory.appendingPathComponent("s47-\(UUID().uuidString)")
        _ = WorkLabel("verify-app.sh orchard-ios > \(absent.path)")
        _ = SlotTile.contents(pool([held("slot-1", "verify-app.sh $(touch \(absent.path)) S-12")]))
        #expect(!FileManager.default.fileExists(atPath: absent.path))
    }

    @Test func aTileReadsAsProjectItemAndKindAndKeepsTheRawLabelWhereItIsSpoken() throws {
        let full = try pools("pools-full.json")
        let tiles = SlotTile.contents(full.pools[0])
        #expect(tiles[0].title == "orchard-ios" && tiles[0].status == "S-12 · verify-app.sh · 9 min")
        #expect(tiles[0].spoken == "slot-1, verify-app.sh orchard-ios S-12, 9 min")
        // A holder nothing confirms keeps its word on the second line, under the project; its whole label is spoken.
        let ghost = SlotTile.contents(full.pools[7])[5]
        #expect(ghost.title == "ghost" && ghost.status == "Not confirmed" && ghost.spoken.contains("verify-app.sh ghost"))
        // Resting the pointer, and the export, keep the label as written.
        #expect(SlotTile.help(ResourceRowsContent.Place(id: "slot-1", state: .held), in: full.pools[0]).contains("verify-app.sh orchard-ios S-12"))
        let export = String(decoding: try full.json(), as: UTF8.self)
        #expect(export.contains("\"verify-app.sh orchard-ios S-12\""))
    }

    @Test func anUnlinkedInspectorRowIsTitledByItsLabelAndStillMarkedUnlinked() throws {
        let unlinked = row("unlinked", label: "verify-app.sh orchard-ios S-12", detail: "verify-app.sh orchard-ios S-12")
        #expect(JobRowView.title(unlinked) == "orchard-ios · S-12 · verify-app.sh")
        // The label as written stays on the row, and VoiceOver says provenance, title and the label.
        #expect(JobRowView.rawLine(unlinked) == "verify-app.sh orchard-ios S-12")
        #expect(JobRowView.spoken(unlinked) == "No run metadata, orchard-ios · S-12 · verify-app.sh, verify-app.sh orchard-ios S-12")
        // Its provenance mark, symbol and word are unlinked's, unchanged.
        #expect(unlinked.provenance == "unlinked" && JobRowView.symbol(unlinked.provenance) == "minus.circle" && JobRowView.role("unlinked") == .secondaryText)
        // A label that does not parse titles the row whole, and is not said twice.
        let plain = row("unlinked", label: "coverage sweep")
        #expect(JobRowView.title(plain) == "coverage sweep" && JobRowView.rawLine(plain) == nil && JobRowView.spoken(plain) == "No run metadata, coverage sweep")
        // The label the provenance carries stands in when the lease's is missing; with none, it is "Unlinked job" as before.
        #expect(JobRowView.title(row("unlinked", label: nil, detail: "sim-gesture orchard")) == "orchard · sim-gesture")
        #expect(JobRowView.title(row("unlinked", label: nil)) == "Unlinked job" && JobRowView.title(row("unlinked", label: "")) == "Unlinked job")
        // Supplied and inferred identity win over anything parsed: titled by their repository, the label never becomes identity.
        let supplied = row("supplied", label: "verify-app.sh orchard-ios S-12", repository: "alpha")
        let inferred = row("inferred", label: "verify-app.sh orchard-ios S-12", detail: "unique-qualified-process-registration", repository: "alpha")
        #expect(JobRowView.title(supplied) == "alpha" && JobRowView.title(inferred) == "alpha")
        #expect(JobRowView.rawLine(supplied) == nil && JobRowView.spoken(supplied) == "Supplied run metadata, alpha")
        // Metadata that could not be used keeps its old title and shows the label as written.
        let unavailable = row("unavailable", label: "verify-app.sh orchard-ios S-12", detail: "metadata does not exist")
        #expect(JobRowView.title(unavailable) == "Unlinked job" && JobRowView.rawLine(unavailable) == "verify-app.sh orchard-ios S-12")
        // The export keeps the label as written and adds no parsed title.
        var content = JobInspectorContent([])
        content.rows = [unlinked]
        let export = String(decoding: try content.json(), as: UTF8.self)
        #expect(export.contains("\"leaseLabel\" : \"verify-app.sh orchard-ios S-12\"") && !export.contains("orchard-ios · S-12"))
    }

    @Test func projectAndItemAreNeverTranslatedAndNoKindWordIsTranslated() throws {
        let full = try pools("pools-full.json")
        let unlinked = row("unlinked", label: "verify-app.sh orchard-ios S-12")
        let english = SlotTile.contents(full.pools[0]).map(\.title)
        var kinds: Set<String> = []
        for raw in try fixtureLabels() { if let kind = WorkLabel(raw).kind { kinds.insert(kind) } }
        #expect(kinds.isSuperset(of: ["verify-app.sh", "render", "simulator reserved", "canary", "sim-gesture", "verify-app.sh --ui"]))
        for language in languages {
            let tiles = SlotTile.contents(full.pools[0], language: language)
            // The heading and the parts beneath are the tooling's own text in every language; only the running time is translated.
            #expect(tiles.map(\.title) == english, Comment(rawValue: language))
            #expect(tiles[0].status == "S-12 · verify-app.sh · " + ResourceText.running(540, language: language), Comment(rawValue: language))
            #expect(JobRowView.title(unlinked, language: language) == "orchard-ios · S-12 · verify-app.sh", Comment(rawValue: language))
            #expect(JobRowView.spoken(unlinked, language: language).hasPrefix(PreviewStrings.text("provenance.unlinked", language: language)))
            // No kind is shown translated, so the catalog holds none of them: each stays as its tool wrote it.
            for kind in kinds {
                #expect(PreviewStrings.bundle(language).localizedString(forKey: kind, value: "MISSING", table: nil) == "MISSING",
                        Comment(rawValue: language + " " + kind))
            }
        }
    }
}
