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
    for name in ["pools-full.json", "pools-partial.json", "devices-mixed.json", "devices-blocked.json", "lockkeeper/mixed.json", "studio-full.json"] {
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

private struct GateRunnerClock: PresentationClock {
    func now() -> Date { Date(timeIntervalSince1970: 1796083320) }
}

/// Each named runner publishes the given PID. An expired reading cannot name a gate.
private func queues(_ runners: [String: Int], failure: String? = nil) throws -> QueuesContent {
    let template = try #require(JSONSerialization.jsonObject(with: try fixture("lockkeeper/mixed.json")) as? [String: Any])
    let readings = try runners.keys.sorted().map { owner in
        var object = template
        var source = try #require(object["source"] as? [String: Any])
        source["key"] = owner
        object["source"] = source
        var authority = try #require(object["authority"] as? [String: Any])
        authority["pid"] = runners[owner]
        object["authority"] = authority
        return RunnerObservation.decode(try JSONSerialization.data(withJSONObject: object), fallbackOwner: owner,
                                        clock: owner == "exodrive" ? GateRunnerClock() : nil)
    }
    let content = QueuesContent(pools: nil, poolFailure: "notObserved", poolAgeSeconds: nil, runners: readings)
    return failure.map { content.mergeLastKnown(reason: $0, ageSeconds: nil) } ?? content
}
/// The full pools as a card shows them beside these queues: the gate pool joined to their runners.
private func shown(_ queues: QueuesContent?) throws -> ResourceRowsContent {
    var content = CardContent.service(.connecting)
    content.resources = try pools("pools-full.json"); content.queues = queues
    return try #require(content.showing(.overview).resources)
}
private func gate(_ resources: ResourceRowsContent) throws -> ResourceRowsContent.Pool { try #require(resources.pools.first { $0.id == "gate" }) }
private func gateClaim(_ id: String, label: String?, runner: Int32?) -> ResourceRowsContent.Claim {
    ResourceRowsContent.Claim(id: id, lease: "occupied", label: label, liveness: "live", ageSeconds: 60, workload: nil, reason: nil,
                              exclusive: false, processID: runner, runnerPID: runner)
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
    @Test func lockkeeperLabelsNameAnExactKeyAndBatch() {
        let raw = "lockkeeper glass-darkly b-0042"
        let label = WorkLabel(raw)
        #expect(label.isLockkeeper && label.project == "glass-darkly" && label.item == "b-0042" && label.kind == "lockkeeper")
        #expect(label.parts.map(\.text).joined() == raw)

        for raw in ["lockkeeper glass-darkly b-0042 extra", "lockkeeper glass-darkly", "lockkeeper  glass-darkly b-0042",
                    "lockkeeper glass-darkly b-0042 ", "lockkeeper glass-darkly b-0042\n",
                    "lockkeeper .glass-darkly b-0042", "other glass-darkly b-0042"] {
            let label = WorkLabel(raw)
            #expect(!label.recognised && label.parts == [.init(role: .whole, text: raw)], Comment(rawValue: raw))
        }
        let verify = WorkLabel("verify-app.sh glass-darkly S-42 (lockkeeper)")
        #expect(!verify.isLockkeeper && verify.item == "S-42" && verify.kind == "lockkeeper")
    }

    @Test func aLockkeeperLabelCanNameTheGateWithoutChangingTheNumberedPlace() throws {
        let runnerData = try fixture("lockkeeper/gating.json")
        // Use a known display title to distinguish the join from simply repeating a parsed project key.
        let publication = try #require(String(data: runnerData, encoding: .utf8))
            .replacingOccurrences(of: "\"example\"", with: "\"lvla\"")
        let runner = RunnerObservation.decode(Data(publication.utf8), fallbackOwner: "lvla")
        let poolData = try #require(String(data: fixture("pools-lockkeeper.json"), encoding: .utf8))
            .replacingOccurrences(of: "lockkeeper example batch-1", with: "lockkeeper lvla batch-1")
        let report = try PoolReport.decode(Data(poolData.utf8))
        var card = CardContent.service(.connecting)
        card.resources = ResourceRowsContent(report, failure: nil, ageSeconds: nil)
        card.queues = QueuesContent(pools: report, poolFailure: nil, poolAgeSeconds: nil, runners: [runner])
        let projected = try #require(card.showing(.overview).resources)
        let gate = try gate(projected)
        let numbered = try #require(projected.pools.first { $0.id == "numbered" })
        #expect(gate.runners?.contains { $0.pid == 86593 } == false)
        let gateTile = try #require(SlotTile.contents(gate).first { $0.id == "slot-gate-86593" })
        #expect(gateTile.title == "Gate · LVLA")
        let help = SlotTile.help(.init(id: "slot-gate-86593", state: .held), in: gate)
        #expect(help.contains("Gate · LVLA") && help.contains("slot-gate-86593"))
        #expect(SlotName("slot-3", in: numbered).readable == "Build slots · 3")
        #expect(SlotName("slot-3", in: numbered).source == .numbered)
    }

    // MARK: Slot names (S-72)
    @Test func aGatePlaceWhoseRunnerMatchesOneQueueReadsGateAndThatProject() throws {
        let read = try queues(["lvla": 86593, "moon-cola": 4104, "exodrive": 86593])
        // Only a queue read now carries its runner: a queue shown from its last word names nobody.
        #expect(read.merge.first { $0.owner == "lvla" }?.runnerPID == 86593 && read.merge.first { $0.owner == "moon-cola" }?.runnerPID == 4104)
        #expect(read.merge.filter { $0.lastKnown }.map(\.owner) == ["exodrive"])
        #expect(read.merge.first { $0.owner == "exodrive" }?.runnerPID == nil)
        let resources = try shown(read)
        let pool = try gate(resources)
        #expect(pool.runners?.contains(SlotName.Runner(pid: 86593, owner: "lvla")) == true)
        // Only a pool keyed by runners is joined.
        #expect(resources.pools.filter { $0.id != "gate" }.allSatisfy { $0.runners == nil })
        let name = SlotName("slot-gate-86593", in: pool)
        #expect(name == SlotName("slot-gate-86593", in: pool) && name.readable == "Gate · LVLA" && name.source == .queue && name.raw == "slot-gate-86593")
        // The tile is headed by it and still keyed by the raw id; the label stays in what is spoken and the resting text.
        let tile = try #require(SlotTile.contents(pool).first { $0.id == "slot-gate-86593" })
        #expect(tile.title == "Gate · LVLA" && !tile.titleIsIdentifier)
        #expect(tile.spoken.hasPrefix("slot-gate-86593, Gate · LVLA, verify-app.sh orchard-merge-queue-runner"))
        let help = SlotTile.help(ResourceRowsContent.Place(id: "slot-gate-86593", state: .held), in: pool)
        #expect(help.contains("Gate · LVLA") && help.contains("slot-gate-86593") && help.contains("verify-app.sh orchard-merge-queue-runner"))
    }
    @Test func noMatchTwoMatchesAndAnUnreadQueueSourceFallBackAndNameNoUnmatchedProject() throws {
        // No queue has this runner: the holder's label names the project.
        let none = SlotName("slot-gate-86594", in: try gate(try shown(try queues(["lvla": 86593]))))
        #expect(none.readable == "Gate · lantern-merge-queue-runner" && none.source == .label)
        // Two queues with the same runner: neither is named.
        let two = SlotName("slot-gate-86593", in: try gate(try shown(try queues(["lvla": 86593, "moon-cola": 86593]))))
        #expect(two.readable == "Gate · orchard-merge-queue-runner" && two.source == .label)
        // A queue source not read now, a card with no queues, and a queue shown from its last word: no runner is matched.
        let unread = try queues(["lvla": 86593], failure: "adapterFailed")
        #expect(SlotName.runners(unread) == nil && SlotName.runners(nil) == nil)
        #expect(try gate(try shown(unread)).runners == nil)
        #expect(SlotName("slot-gate-86593", in: try gate(try shown(unread))).source == .label)
        #expect(SlotName("slot-gate-86593", in: try gate(try shown(nil))).source == .label)
        let kept = SlotName("slot-gate-86593", in: try gate(try shown(try queues(["exodrive": 86593]))))
        #expect(kept.source == .label)
        // With no label that names a project, the pool's name and the raw id; nothing names an unmatched project.
        var pool = try gate(try shown(try queues(["lvla": 86593])))
        pool = ResourceRowsContent.Pool(id: pool.id, poolClass: pool.poolClass, claimKind: pool.claimKind, owner: pool.owner, state: pool.state,
                                        capacity: pool.capacity, capacityOrigin: pool.capacityOrigin, held: 2, unknown: 0, free: pool.free,
                                        claims: [gateClaim("slot-gate-7", label: "runner", runner: 7), gateClaim("slot-gate-8", label: nil, runner: 8)],
                                        slots: ["slot-gate-7", "slot-gate-8"], members: [], waitsRecorded: true, waiting: 0, runners: pool.runners)
        for id in ["slot-gate-7", "slot-gate-8"] {
            let name = SlotName(id, in: pool)
            #expect(name.readable == "Landing gates · " + id && name.source == .pool && !name.namesItsWork)
            #expect(!name.readable.contains("LVLA"))
            // The tile keeps what it showed before: the holder's label, or the raw id.
            let tile = try #require(SlotTile.contents(pool).first { $0.id == id })
            #expect(tile.title == (id == "slot-gate-7" ? "runner" : "No label recorded"))
        }
        for name in [none, two, kept] { #expect(!name.readable.contains("LVLA") && !name.readable.contains("Moon Cola")) }
    }
    @Test func aNumberedPlaceReadsAsItsPoolAndOrdinalAndAnUnknownIdIsShownRaw() throws {
        let full = try pools("pools-full.json")
        let numbered = full.pools[0]
        #expect(SlotName("slot-3", in: numbered).readable == "Build slots · 3" && SlotName("slot-3", in: numbered).source == .numbered)
        #expect(SlotName("slot-12", in: numbered).readable == "Build slots · 12")
        for odd in ["slot-0", "slot-x", "slot-03", "slot-", "numbered#5", "ios-6", "slot-gate-x"] {
            #expect(SlotName(odd, in: numbered).readable == odd && SlotName(odd, in: numbered).source == .raw, Comment(rawValue: odd))
        }
        // A place of another pool's shape keeps its id: `slot-3` names an ordinal only in the numbered pool.
        let ios = try #require(full.pools.first { $0.id == "ui-gate-ios" })
        #expect(SlotName("ios-6", in: ios).readable == "ios-6" && SlotName("slot-3", in: ios).source == .raw)
    }
    @Test func theRestingTextTheSidebarAndTheExportStillHoldTheRawId() throws {
        let resources = try shown(try queues(["lvla": 86593]))
        let key = SlotSelection.key(pool: "gate", place: "slot-gate-86593")
        // `--select` still takes the raw key, and the sidebar writes it and the gate's name in its facts.
        let options = try PreviewOptions.parse(["--observe-snapshot", "/s.json", "--pools-snapshot", "/p.json", "--destination", "overview",
                                                "--select", key, "--capture", "/tmp/out.png"])
        #expect(options.select == key)
        let selection = try #require(SlotSelection.select(key, in: resources))
        let sidebar = try #require(selection.sidebar(resources: resources, inspector: nil))
        #expect(sidebar.key == key && sidebar.facts?.contains("slot-gate-86593") == true && sidebar.facts?.contains("Gate · LVLA") == true)
        // The export keys every place by its raw id and writes the readable name beside it.
        let export = try #require(JSONSerialization.jsonObject(with: try resources.json()) as? [String: Any])
        let rows = try #require(export["pools"] as? [[String: Any]])
        let places = try #require(rows.first { $0["id"] as? String == "gate" }?["places"] as? [[String: Any]])
        let place = try #require(places.first { $0["id"] as? String == "slot-gate-86593" })
        #expect(place["name"] as? String == "Gate · LVLA" && (place["help"] as? String)?.contains("slot-gate-86593") == true)
        let first = try #require((rows.first { $0["id"] as? String == "numbered" }?["places"] as? [[String: Any]])?.first)
        #expect(first["id"] as? String == "slot-1" && first["name"] as? String == "Build slots · 1")
        // A changed name changes no key: selection, history and motion still join on the raw id.
        #expect(SlotTile.contents(try gate(resources)).map(\.id) == ResourceRowsContent.places(try gate(resources)).map(\.id))
    }
    @Test func aRunnerPublicationNeedsAProcessIDToNameAGate() throws {
        let plain = RunnerObservation.read(repository.appendingPathComponent("Tests/Fixtures/lockkeeper/mixed.json"))
        #expect(plain.publication?.authority.pid == 4102)
        for pid: Any? in [nil, "86593", ["nested": 1]] {
            var object = try #require(JSONSerialization.jsonObject(with: try fixture("lockkeeper/mixed.json")) as? [String: Any])
            var authority = try #require(object["authority"] as? [String: Any])
            authority["pid"] = pid
            object["authority"] = authority
            let read = RunnerObservation.decode(try JSONSerialization.data(withJSONObject: object), fallbackOwner: "lvla")
            #expect(read.owner == "lvla" && read.publication == nil && read.reason == "malformed")
            let queues = QueuesContent(pools: nil, poolFailure: "notObserved", poolAgeSeconds: nil, runners: [read])
            #expect(queues.merge.first?.runnerPID == nil)
        }
    }
    @Test func gateAndThePoolNamesExistInEveryLanguageAndProjectsAreNeverTranslated() throws {
        let pool = try gate(try shown(try queues(["lvla": 86593])))
        let numbered = try pools("pools-full.json").pools[0]
        for language in languages {
            let note = Comment(rawValue: language)
            for key in ["slots.gate", "slots.numbered", "slots.pooled", "pools.name.gate", "pools.name.numbered"] {
                #expect(PreviewStrings.bundle(language).localizedString(forKey: key, value: "MISSING", table: nil) != "MISSING", note)
            }
            let gate = SlotName("slot-gate-86593", in: pool, language: language).readable
            #expect(gate.hasSuffix(" · LVLA") && !gate.contains("%"), note)
            #expect(SlotName("slot-gate-86594", in: pool, language: language).readable.hasSuffix(" · lantern-merge-queue-runner"), note)
            let slot = SlotName("slot-3", in: numbered, language: language).readable
            #expect(slot == ResourceText.pool("numbered", language: language) + " · 3", note)
        }
        #expect(SlotName("slot-gate-86593", in: pool, language: "ja").readable == "ゲート · LVLA")
    }
}
