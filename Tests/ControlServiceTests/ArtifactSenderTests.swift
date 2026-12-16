import AppKit
import Foundation
import SignalboxCore
import Testing
@testable import SignalboxControl

// MARK: - Helpers

private func scratch() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("sender-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url.resolvingSymlinksInPath()
}
/// Writes the synthetic package, runs the body and always removes the sealed read-only tree.
private func withPackage(extra: [String: Data] = [:], mutate: (inout [ArtifactEntry]) -> Void = { _ in },
                         _ body: (TransferFixture.Package, URL) throws -> Void) throws {
    let root = try scratch()
    defer { try? TransferFixture.remove(root); try? FileManager.default.removeItem(at: root) }
    try body(try TransferFixture.write(into: root, extraFiles: extra, mutate: mutate), root)
}
private func send(_ package: TransferFixture.Package, request: ProductRequest? = nil, product: TrustedProduct? = nil,
                  capabilities: WorkerCapabilities = TransferFixture.capabilities, sink: CollectingSink = CollectingSink(),
                  sender: ArtifactSender = ArtifactSender()) -> (Result<ProductPlan, ProductRefusal>, CollectingSink, [TransferProgress]) {
    var seen: [TransferProgress] = []
    let result = sender.send(product ?? package.product, request: request ?? package.request, capabilities: capabilities, to: sink) { seen.append($0) }
    return (result, sink, seen)
}
private func refusal(_ result: Result<ProductPlan, ProductRefusal>) -> ProductRefusal? {
    if case .failure(let refusal) = result { return refusal }
    return nil
}
private func request(_ base: ProductRequest, candidate: String? = nil, plan: String? = nil, configuration: String? = nil,
                     partition: ArtifactPartition? = nil, environment: ArtifactEnvironment? = nil) -> ProductRequest {
    ProductRequest(manifestDigest: base.manifestDigest, candidateTree: candidate ?? base.candidateTree, plan: plan ?? base.plan,
                   configuration: configuration ?? base.configuration, partition: partition ?? base.partition,
                   environment: environment ?? base.environment)
}
private func capabilities(arch: String = "arm64", xcodeBuild: String = "18C99", runtime: String = "iOS-27-2", model: String = "iPhone-17",
                          kinds: [WorkKind] = [.simulatorUnit], places: Int = 1) -> WorkerCapabilities {
    WorkerCapabilities(architecture: arch, operatingSystemVersion: "27.2", operatingSystemBuild: "24C101", xcodeVersion: "27.2",
        xcodeBuild: xcodeBuild, simulators: [SimulatorCapability(runtimeIdentifier: runtime, runtimeBuild: "24C101", modelIdentifiers: [model])],
        verifierVersion: "fixture-verifier", protocolVersion: ProtocolVersion(major: 1, minor: 1), availableStorageBytes: 1_000_000_000,
        capacities: [ResourceCapacity(poolKind: "simulator", count: UInt32(places))], allowedWorkKinds: kinds)
}
private func untouched(_ sink: CollectingSink) -> Bool { sink.events.isEmpty && sink.header == nil && sink.members.isEmpty }

@Suite(.serialized) @MainActor struct ArtifactSenderTests {
    /// B-24 with Core B-03: a product whose header and manifest are each over 64 KiB (Moon Cola's are about 167 KB and
    /// 204 KB) is packaged, and its offer encodes as one control frame. The header's own bound is the 4 MiB metadata
    /// bound; a header over it is refused as `tooLarge at header` before the sink holds anything.
    @Test func aHeaderOverSixtyFourKiBIsPackagedAndOfferedAndOneOverItsBoundIsRefused() throws {
        let extra = Dictionary(uniqueKeysWithValues: (0..<400).map { index in
            (String(format: "member-%04d-", index) + String(repeating: "r", count: 96) + ".txt", Data("member \(index)".utf8))
        })
        try withPackage(extra: extra) { package, _ in
            let evidence = ArtifactRemoteEvidence(manifestDigest: package.product.manifestDigest, relocationVerified: true)
            let paired = try ArtifactSender().package(package.product, request: package.request,
                                                      capabilities: TransferFixture.capabilities, evidence: evidence)
            let size = LinkWire.count(header: paired.bytes.prefix(4))
            #expect(size > 65_536)
            let header = try JSONDecoder().decode(ProductHeader.self, from: paired.bytes.dropFirst(4).prefix(size))
            #expect(header.members.count > 400)
            let machine = MachineIdentity(installationID: UUID())
            let session = ProductSession(controller: ControllerIdentity(machine: machine, instanceID: UUID(), epoch: 1),
                                         presentationID: UUID(), worker: MachineIdentity(installationID: UUID()))
            let offer = try paired.offer(on: session)
            #expect(offer.count > 65_536 + 4)
            #expect(try ProductTransfer(request: offer, session: session).offer.byteCount == UInt64(paired.bytes.count))
            #expect(SenderLimits().maximumMetadataBytes == 4 * 1024 * 1024)
            let exact = PackageSink(headerLimit: size)
            try exact.begin(header)
            #expect(exact.bytes.count == size + 4)
            let short = PackageSink(headerLimit: size - 1)
            #expect(throws: ProductRefusal(.tooLarge, path: "header")) { try short.begin(header) }
            #expect(short.bytes.isEmpty && ProductRefusal(.tooLarge, path: "header").detail == "tooLarge at header")
        }
    }

    @Test func pairedOfferRequiresExactRelocationProofAndUnchangedMembers() throws {
        try withPackage { package, _ in
            func prepare(_ digest: ArtifactDigest, relocated: Bool = true, chunk: Int = 1024) throws -> PairedPackage {
                var sender = ArtifactSender()
                sender.limits.chunkBytes = chunk
                return try sender.package(package.product, request: package.request, capabilities: TransferFixture.capabilities,
                    evidence: ArtifactRemoteEvidence(manifestDigest: digest, relocationVerified: relocated))
            }
            let digest = package.product.manifestDigest
            #expect(throws: ProductRefusal(.eligibility(.relocationUnverified))) { try prepare(digest, relocated: false) }
            #expect(throws: ProductRefusal(.eligibility(.proofDigestMismatch))) { try prepare(ArtifactDigest(content: Data())) }
            for count in [0, ProductTransfer.maximumChunkBytes + 1] {
                #expect(throws: ProductRefusal(.tooLarge)) { try prepare(digest, chunk: count) }
            }
            let packageBytes = try prepare(digest).bytes
            let size = LinkWire.count(header: packageBytes.prefix(4))
            let header = try JSONDecoder().decode(ProductHeader.self, from: packageBytes.dropFirst(4).prefix(size))
            #expect(header.manifestDigest == digest && header.provenanceDigest == package.product.provenanceDigest)
            var offset = size + 4
            for member in header.members {
                let bytes = packageBytes.dropFirst(offset).prefix(member.size)
                #expect(ArtifactDigest(content: bytes) == member.digest)
                #expect(bytes == (try Data(contentsOf: package.product.root.appendingPathComponent(member.path))))
                offset += member.size
            }
            #expect(offset == packageBytes.count)
            let file = package.payload.appendingPathComponent("Fixture.xctestrun")
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
            try Data("changed".utf8).write(to: file)
            #expect(throws: ProductRefusal.self) { try prepare(digest) }
        }
    }

    // MARK: Mismatch refuses sending

    @Test func aMismatchedCandidatePlanConfigurationOrPartitionRefusesBeforeAnythingIsAdmitted() throws {
        try withPackage { package, _ in
            let other = ArtifactPartition(identifier: "other", kind: .simulatorUnit, bundlePaths: ["Fixture.app"],
                                          testIdentifiers: [], excludedTestIdentifiers: [], isResidual: true)
            let cases: [(ProductRequest, ArtifactRejection)] = [
                (request(package.request, candidate: "another-tree"), .candidateMismatch),
                (request(package.request, plan: "Other"), .planMismatch),
                (request(package.request, configuration: "Release"), .configurationMismatch),
                (request(package.request, partition: other), .partitionMismatch),
            ]
            for (asked, expected) in cases {
                let (result, sink, seen) = send(package, request: asked)
                #expect(refusal(result)?.reason == .eligibility(expected))
                #expect(untouched(sink), Comment(rawValue: expected.rawValue))
                #expect(seen.last?.stage == .refused && seen.allSatisfy { $0.sentBytes == 0 })
            }
        }
    }
    @Test func aWorkerWithAnotherXcodeRuntimeModelArchitectureOrNoPlaceIsNeverSent() throws {
        try withPackage { package, _ in
            let cases: [(WorkerCapabilities, ArtifactRejection)] = [
                (capabilities(xcodeBuild: "18C100"), .xcodeMismatch),
                (capabilities(arch: "x86_64"), .architectureMismatch),
                (capabilities(runtime: "iOS-26-0"), .runtimeMismatch),
                (capabilities(model: "iPad-13"), .modelMismatch),
                (capabilities(kinds: [.simulatorUI]), .workKindNotAllowed),
                (capabilities(places: 0), .noSimulatorCapacity),
            ]
            for (worker, expected) in cases {
                let (result, sink, _) = send(package, capabilities: worker)
                #expect(refusal(result)?.reason == .eligibility(expected), Comment(rawValue: expected.rawValue))
                #expect(untouched(sink))
            }
            let toolchain = ArtifactEnvironment(sdk: "iphonesimulator", architecture: "arm64", xcodeVersion: "27.2", xcodeBuild: "18C99",
                runtimeIdentifier: "iOS-27-2", runtimeBuild: "24C101", modelIdentifier: "iPhone-17", verifierVersion: "another-verifier")
            let (result, sink, _) = send(package, request: request(package.request, environment: toolchain))
            #expect(refusal(result)?.reason == .eligibility(.environmentMismatch) && untouched(sink))
        }
    }
    @Test func theTrustedDigestsDecideAndThePackageNeverVouchesForItself() throws {
        try withPackage { package, _ in
            let wrong = ArtifactDigest(content: Data("not this product".utf8))
            let trusted = package.product
            var (result, sink, _) = send(package, product: TrustedProduct(root: trusted.root, manifestDigest: wrong, provenanceDigest: trusted.provenanceDigest))
            #expect(refusal(result)?.reason == .eligibility(.manifestDigestMismatch) && untouched(sink))
            (result, sink, _) = send(package, product: TrustedProduct(root: trusted.root, manifestDigest: trusted.manifestDigest, provenanceDigest: wrong))
            #expect(refusal(result)?.reason == .provenance && untouched(sink))
            // The request names a digest too; a request for some other product is refused even though the package is sound.
            let asked = ProductRequest(manifestDigest: wrong, candidateTree: package.request.candidateTree, plan: package.request.plan,
                                       configuration: package.request.configuration, partition: package.request.partition,
                                       environment: package.request.environment)
            (result, sink, _) = send(package, request: asked)
            #expect(refusal(result)?.reason == .eligibility(.manifestDigestMismatch) && untouched(sink))
        }
    }

    // MARK: A complete package keeps its declarations

    @Test func aCompletePackageCrossesWithEveryHashModeLinkAndSignatureDeclarationUnchanged() throws {
        try withPackage { package, root in
            var sender = ArtifactSender(); sender.limits.chunkBytes = 7
            let (result, sink, seen) = send(package, sender: sender)
            let plan = try result.get()
            #expect(plan.manifest == package.manifest && plan.manifestDigest == package.product.manifestDigest)
            #expect(sink.header?.manifestDigest == package.product.manifestDigest && sink.header?.provenanceDigest == package.product.provenanceDigest)
            // Only regular files cross: the manifest, the seal and every declared payload file. Links and modes ride in the manifest.
            let names = Set(sink.members.keys)
            #expect(names == ["manifest.json", "seal.json", "payload/Fixture.xctestrun", "payload/Fixture.app/Fixture",
                              "payload/Fixture.app/Info.plist", "payload/Dep.framework/Dep"])
            for (name, data) in sink.members {
                let source = package.product.root.appendingPathComponent(name)
                #expect(data == (try Data(contentsOf: source)), Comment(rawValue: name))
                #expect(plan.members.first { $0.path == name }?.digest == ArtifactDigest(content: data))
            }
            #expect(sink.members["seal.json"] == package.sealBytes)
            let received = try JSONDecoder().decode(ArtifactManifest.self, from: sink.members["manifest.json"]!)
            #expect(received.entries.contains { $0.path == "Fixture.app/DepLink" && $0.kind == .symbolicLink && $0.linkTarget == "../Dep.framework" })
            #expect(received.entries.contains { $0.path == "Fixture.app/Fixture" && $0.mode == 0o555 })
            #expect(try received.digest() == package.product.manifestDigest)
            #expect(plan.signedPaths == ["payload/Fixture.app"])
            // Bounded, ordered chunks: no chunk exceeds the limit and offsets within a member only grow by what was sent.
            var next: [String: Int] = [:]
            for case .chunk(let name, let offset) in sink.events {
                #expect(offset == next[name, default: 0])
                next[name] = offset + min(7, sink.members[name]!.count - offset)
            }
            #expect(sink.events.first == .begin && sink.events.last == .finish)
            // The link and the sealed modes survive on disk too: nothing was rewritten.
            #expect(try FileManager.default.destinationOfSymbolicLink(atPath: package.payload.appendingPathComponent("Fixture.app/DepLink").path) == "../Dep.framework")
            _ = root
            #expect(seen.first?.stage == .verifying && seen.last?.stage == .sent)
        }
    }
    @Test func progressIsBoundedMonotoneAndMakesNoCompilationOrSimulatorClaim() throws {
        try withPackage { package, _ in
            var sender = ArtifactSender(); sender.limits.chunkBytes = 5
            let (result, _, seen) = send(package, sender: sender)
            let plan = try result.get()
            #expect(seen.map(\.sentBytes) == seen.map(\.sentBytes).sorted() && seen.last?.sentBytes == plan.totalBytes)
            #expect(seen.allSatisfy { $0.sentBytes <= $0.totalBytes && $0.sentMembers <= $0.members })
            #expect(seen.contains { $0.stage == .sending && $0.sentBytes > 0 && $0.sentBytes < $0.totalBytes })
            // The progress value has nothing but transport counters.
            let fields = Set(Mirror(reflecting: seen[0]).children.compactMap(\.label))
            #expect(fields == ["stage", "sentBytes", "totalBytes", "sentMembers", "members"])
            let stages = Set(seen.map(\.stage))
            #expect(stages.isSubset(of: [.verifying, .sending, .sent]))
            // A zero-byte member still sends one empty chunk, so it is named and counted.
        }
        try withPackage(extra: ["Fixture.app/empty": Data()]) { package, _ in
            let (result, sink, _) = send(package)
            _ = try result.get()
            #expect(sink.members["payload/Fixture.app/empty"] == Data())
        }
    }

    // MARK: Traversal, escape, undeclared and missing fail before admission

    @Test func aTraversalEscapingLinkUndeclaredOrMissingMemberFailsBeforeTransferAdmission() throws {
        let declaredTraversal: (inout [ArtifactEntry]) -> Void = {
            $0.append(ArtifactEntry(path: "../outside", kind: .file, digest: ArtifactDigest(content: Data()), mode: 0o444))
        }
        let escapingLink: (inout [ArtifactEntry]) -> Void = {
            $0.append(ArtifactEntry(path: "Fixture.app/Out", kind: .symbolicLink, mode: 0o755, linkTarget: "../../../etc/passwd"))
        }
        let danglingLink: (inout [ArtifactEntry]) -> Void = {
            $0.append(ArtifactEntry(path: "Fixture.app/Dangling", kind: .symbolicLink, mode: 0o755, linkTarget: "Nowhere"))
        }
        let missing: (inout [ArtifactEntry]) -> Void = {
            $0.append(ArtifactEntry(path: "Fixture.app/Missing", kind: .file, digest: ArtifactDigest(content: Data("x".utf8)), mode: 0o444))
        }
        let cases: [((inout [ArtifactEntry]) -> Void, ArtifactRejection)] = [
            (declaredTraversal, .unsafePath), (escapingLink, .escapingLink), (danglingLink, .undeclaredPath), (missing, .missingEntry),
        ]
        for (mutate, expected) in cases {
            try withPackage(mutate: mutate) { package, _ in
                // The manifest changed, so its digest changed; the trusted digests follow it as the producer would have sealed it.
                let (result, sink, _) = send(package)
                #expect(refusal(result)?.reason == .eligibility(expected), Comment(rawValue: expected.rawValue))
                #expect(untouched(sink))
            }
        }
        // An undeclared member on disk.
        try withPackage { package, _ in
            let stray = package.payload.appendingPathComponent("Fixture.app/stray.txt")
            chmod(package.payload.appendingPathComponent("Fixture.app").path, 0o755)
            try Data("stray".utf8).write(to: stray)
            let (result, sink, _) = send(package)
            #expect(refusal(result) == ProductRefusal(.eligibility(.unexpectedEntry), path: "Fixture.app/stray.txt"))
            #expect(untouched(sink))
        }
        // A declared member removed from disk.
        try withPackage { package, _ in
            let app = package.payload.appendingPathComponent("Fixture.app")
            chmod(app.path, 0o755); try FileManager.default.removeItem(at: app.appendingPathComponent("Info.plist")); chmod(app.path, 0o555)
            let (result, sink, _) = send(package)
            #expect(refusal(result) == ProductRefusal(.eligibility(.missingEntry), path: "Fixture.app/Info.plist"))
            #expect(untouched(sink))
        }
    }
    @Test func aCorruptedMemberIsNamedAndNothingIsSent() throws {
        try withPackage { package, _ in
            let member = package.payload.appendingPathComponent("Dep.framework/Dep")
            chmod(member.path, 0o644); try Data("tampered".utf8).write(to: member); chmod(member.path, 0o555)
            let (result, sink, seen) = send(package)
            #expect(refusal(result) == ProductRefusal(.eligibility(.entryDigestMismatch), path: "Dep.framework/Dep"))
            #expect(untouched(sink) && seen.last?.stage == .refused)
        }
        // A changed mode is also a refusal: the declaration says the file is executable and read-only.
        try withPackage { package, _ in
            let member = package.payload.appendingPathComponent("Dep.framework/Dep")
            chmod(member.path, 0o644)
            let (result, sink, _) = send(package)
            #expect(refusal(result) == ProductRefusal(.eligibility(.entryMetadataMismatch), path: "Dep.framework/Dep"))
            #expect(untouched(sink))
        }
    }
    @Test func aMemberThatChangesAfterVerificationIsNeverSentAndTheSinkIsToldToDiscard() throws {
        try withPackage { package, _ in
            final class Racing: ProductSink {
                let inner = CollectingSink(); let file: URL
                init(_ file: URL) { self.file = file }
                func begin(_ header: ProductHeader) throws {
                    try inner.begin(header)
                    chmod(file.path, 0o644); try Data("changed after verify".utf8).write(to: file)
                }
                func chunk(member: String, offset: Int, bytes: Data) throws { try inner.chunk(member: member, offset: offset, bytes: bytes) }
                func finish() throws { try inner.finish() }
                func abort(_ refusal: ProductRefusal) { inner.abort(refusal) }
            }
            let sink = Racing(package.payload.appendingPathComponent("Dep.framework/Dep"))
            var seen: [TransferProgress] = []
            let result = ArtifactSender().send(package.product, request: package.request, capabilities: TransferFixture.capabilities, to: sink) { seen.append($0) }
            #expect(refusal(result)?.reason == .changedDuringSend)
            #expect(sink.inner.aborted?.reason == .changedDuringSend && sink.inner.members["payload/Dep.framework/Dep"] == nil)
            #expect(seen.last?.stage == .refused && !sink.inner.events.contains(.finish))
        }
    }

    // MARK: Package shape, trust and what must never travel

    @Test func theSealAndPackageShapeMustMatchWhatTheVerifierPublished() throws {
        try withPackage { package, root in
            // Extra member beside the three the producer publishes.
            let extra = package.product.root.appendingPathComponent("notes.txt")
            try Data("x".utf8).write(to: extra)
            #expect(refusal(send(package).0)?.reason == .packageShape)
            try FileManager.default.removeItem(at: extra)
            // A seal naming another manifest.
            let object = try JSONSerialization.jsonObject(with: package.sealBytes) as! [String: Any]
            var changed = object
            changed["manifestDigest"] = ["sha256": ArtifactDigest(content: Data("other".utf8)).sha256]
            let sealURL = package.product.root.appendingPathComponent("seal.json")
            let forged = try JSONSerialization.data(withJSONObject: changed, options: [.sortedKeys])
            try forged.write(to: sealURL)
            let trusted = TrustedProduct(root: package.product.root, manifestDigest: package.product.manifestDigest,
                                         provenanceDigest: ArtifactDigest(content: forged))
            #expect(refusal(send(package, product: trusted).0)?.reason == .provenance)
            // A signature declaration for a member nobody declared.
            changed = object
            changed["signatures"] = ["Nowhere.app": "x"]
            let undeclared = try JSONSerialization.data(withJSONObject: changed, options: [.sortedKeys])
            try undeclared.write(to: sealURL)
            let again = TrustedProduct(root: package.product.root, manifestDigest: package.product.manifestDigest,
                                       provenanceDigest: ArtifactDigest(content: undeclared))
            #expect(refusal(send(package, product: again).0) == ProductRefusal(.signatureDeclaration, path: "Nowhere.app"))
            // A symbolic link cannot carry a signature declaration.
            changed["signatures"] = ["Fixture.app/DepLink": "x"]
            let linked = try JSONSerialization.data(withJSONObject: changed, options: [.sortedKeys])
            try linked.write(to: sealURL)
            let viaLink = TrustedProduct(root: package.product.root, manifestDigest: package.product.manifestDigest,
                                         provenanceDigest: ArtifactDigest(content: linked))
            #expect(refusal(send(package, product: viaLink).0)?.reason == .signatureDeclaration)
            // Unparseable seal and unparseable manifest.
            try Data("{".utf8).write(to: sealURL)
            let broken = TrustedProduct(root: package.product.root, manifestDigest: package.product.manifestDigest,
                                        provenanceDigest: ArtifactDigest(content: Data("{".utf8)))
            #expect(refusal(send(package, product: broken).0)?.reason == .provenance)
            try Data("{".utf8).write(to: package.product.root.appendingPathComponent("manifest.json"))
            #expect(refusal(send(package, product: broken).0)?.reason == .eligibility(.invalidManifest))
            _ = root
        }
    }
    @Test func aLinkedOrRelativeOrAbsentPackageRootIsNotRead() throws {
        try withPackage { package, root in
            let link = root.appendingPathComponent("link")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: package.product.root)
            let viaLink = TrustedProduct(root: link, manifestDigest: package.product.manifestDigest, provenanceDigest: package.product.provenanceDigest)
            #expect(refusal(send(package, product: viaLink).0)?.reason == .unreadable)
            let relative = TrustedProduct(root: URL(fileURLWithPath: "package"), manifestDigest: package.product.manifestDigest,
                                          provenanceDigest: package.product.provenanceDigest)
            #expect(refusal(send(package, product: relative).0)?.reason == .unreadable)
            let absent = TrustedProduct(root: root.appendingPathComponent("absent"), manifestDigest: package.product.manifestDigest,
                                        provenanceDigest: package.product.provenanceDigest)
            #expect(refusal(send(package, product: absent).0)?.reason == .unreadable)
            // A member that is a symbolic link where a file belongs is never followed.
            #expect(throws: ProductRefusal.self) { try ArtifactSender.readRegular(link, limit: 10, as: "link") }
            #expect(throws: ProductRefusal.self) { try ArtifactSender.readRegular(root.appendingPathComponent("absent"), limit: 10, as: "absent") }
        }
    }
    @Test func credentialsSigningMaterialCachesAndKeyBytesNeverEnterAPackage() throws {
        for forbidden in ["Fixture.app/embedded.mobileprovision", "Fixture.app/signing.p12", "Fixture.app/.env", "Fixture.app/.git/config",
                          "DerivedData/x", "Fixture.app/id_rsa.pub", "Fixture.app/key.PEM"] {
            try withPackage(extra: [forbidden: Data("benign".utf8)]) { package, _ in
                let (result, sink, _) = send(package)
                #expect(refusal(result)?.reason == .forbiddenMember, Comment(rawValue: forbidden))
                #expect(untouched(sink))
            }
        }
        // A harmless name holding private key text is refused by content, even undeclared.
        try withPackage(extra: ["Fixture.app/notes.txt": Data("-----BEGIN PRIVATE KEY-----\nabc".utf8)]) { package, _ in
            let (result, sink, _) = send(package)
            #expect(refusal(result) == ProductRefusal(.forbiddenMember, path: "Fixture.app/notes.txt") && untouched(sink))
        }
        #expect(!ArtifactSender.isForbidden("Fixture.app/Info.plist") && !ArtifactSender.isForbidden("Dep.framework/Dep"))
        #expect(ArtifactSender.holdsPrivateKey(Data("-----BEGIN OPENSSH PRIVATE KEY-----".utf8)))
        #expect(!ArtifactSender.holdsPrivateKey(Data("public".utf8)))
    }
    @Test func hardLinksSpecialModesAndOversizePackagesAreRefused() throws {
        try withPackage { package, _ in
            let app = package.payload.appendingPathComponent("Fixture.app")
            chmod(app.path, 0o755)
            #expect(link(app.appendingPathComponent("Info.plist").path, app.appendingPathComponent("Alias").path) == 0)
            let (result, sink, _) = send(package)
            #expect(refusal(result)?.reason == .hardLinked && untouched(sink))
        }
        try withPackage { package, _ in
            let file = package.payload.appendingPathComponent("Fixture.app/Info.plist")
            chmod(file.path, 0o4444)
            #expect(refusal(send(package).0)?.reason == .unreadable)
        }
        try withPackage { package, _ in
            var small = ArtifactSender(); small.limits.maximumBytes = 10
            #expect(refusal(send(package, sender: small).0)?.reason == .tooLarge)
            var few = ArtifactSender(); few.limits.maximumEntries = 3
            #expect(refusal(send(package, sender: few).0)?.reason == .tooLarge)
            var tiny = ArtifactSender(); tiny.limits.maximumMetadataBytes = 4
            #expect(refusal(send(package, sender: tiny).0)?.reason == .tooLarge)
        }
        // A sink budget smaller than the product: sizes sum to the total the header announced.
        try withPackage { package, _ in
            let plan = try ArtifactSender().prepare(package.product, request: package.request, capabilities: TransferFixture.capabilities).get()
            #expect(plan.totalBytes == plan.members.map(\.size).reduce(0, +) && plan.members.count == 6)
        }
    }

    /// B-23: one product bound for both ends holds a real app-hosted unit product. The bound is judged on sizes alone, so
    /// nothing that large is written or read: a sparse member one byte past it is refused on its size before a byte is
    /// read, naming its path, and the refusal reads as its reason and path for the pilot's issues.
    @Test func theProductBoundHoldsExactlyTwoHundredFiftySixMiB() throws {
        let bound = 256 * 1024 * 1024
        let limits = SenderLimits()
        #expect(limits.maximumBytes == bound)
        // Exactly the bound and Moon Cola's 107,139,188-byte product (over the old 64 MiB bound) are held; one byte more is not.
        #expect(limits.holds(bound) && limits.holds(107_139_188) && !limits.holds(bound + 1) && !limits.holds(-1))
        try withPackage { package, _ in
            let plan = try ArtifactSender().prepare(package.product, request: package.request, capabilities: TransferFixture.capabilities).get()
            let payload = plan.members.filter { $0.path.hasPrefix("payload/") }.reduce(0) { $0 + $1.size }
            // Sorted last, so everything else in the payload has been counted when it is reached.
            let sparse = package.payload.appendingPathComponent("zz-oversized")
            #expect(FileManager.default.createFile(atPath: sparse.path, contents: nil))
            let handle = try FileHandle(forWritingTo: sparse)
            try handle.truncate(atOffset: UInt64(bound - payload + 1))
            try handle.close()
            let (result, sink, _) = send(package)
            #expect(refusal(result) == ProductRefusal(.tooLarge, path: "zz-oversized") && untouched(sink))
            #expect(refusal(result)?.detail == "tooLarge at zz-oversized")
        }
        #expect(ProductRefusal(.eligibility(.xcodeMismatch)).detail == "xcodeMismatch" && ProductRefusal(.tooLarge).detail == "tooLarge")
    }

    // MARK: Transport

    @Test func aDroppedLinkStopsTheTransferAndIsNeverReportedAsSent() throws {
        try withPackage { package, _ in
            var sender = ArtifactSender(); sender.limits.chunkBytes = 16
            let (result, sink, seen) = send(package, sink: CollectingSink(failAfterBytes: 40), sender: sender)
            #expect(refusal(result)?.reason == .transportFailed)
            #expect(sink.aborted?.reason == .transportFailed && !sink.events.contains(.finish))
            #expect(seen.last?.stage == .refused && (seen.last?.sentBytes ?? 0) > 0 && seen.last!.sentBytes <= 40)
            final class Closed: ProductSink {
                var aborted = false
                func begin(_ header: ProductHeader) throws { throw CollectingSink.Dropped() }
                func chunk(member: String, offset: Int, bytes: Data) throws {}
                func finish() throws {}
                func abort(_ refusal: ProductRefusal) { aborted = true }
            }
            let closed = Closed()
            let early = ArtifactSender().send(package.product, request: package.request, capabilities: TransferFixture.capabilities, to: closed)
            #expect(refusal(early)?.reason == .transportFailed && !closed.aborted)
            final class Failing: ProductSink {
                func begin(_ header: ProductHeader) throws {}
                func chunk(member: String, offset: Int, bytes: Data) throws {}
                func finish() throws { throw CollectingSink.Dropped() }
                func abort(_ refusal: ProductRefusal) {}
            }
            #expect(refusal(ArtifactSender().send(package.product, request: package.request, capabilities: TransferFixture.capabilities, to: Failing()))?.reason == .transportFailed)
        }
    }
    @Test func theSinkRefusingAnOutOfOrderChunkIsATransportFailure() throws {
        let sink = CollectingSink()
        try sink.chunk(member: "a", offset: 0, bytes: Data([1, 2]))
        #expect(throws: (any Error).self) { try sink.chunk(member: "a", offset: 5, bytes: Data([3])) }
    }

    // MARK: Replay, content and launcher

    @Test func everyScenarioReplaysDeterministicallyThroughTheRealSenderAndCleansItsPackage() throws {
        let root = try scratch(); defer { try? FileManager.default.removeItem(at: root) }
        let sent = try TransferReplay.run("sent", scratch: root)
        #expect(sent.stage == "sent" && sent.sentBytes == sent.totalBytes && sent.sentMembers == sent.members && sent.members == 6)
        #expect(sent.symbolicLinks == 1 && sent.executableFiles == 2 && sent.signedPaths == ["payload/Fixture.app"])
        #expect(sent.refusal == nil && sent.receiverVerified == false && sent.remoteExecutionEligible == false && sent.fullGateProof == false)
        #expect(try TransferReplay.run("sent", scratch: root) == sent)
        let progress = try TransferReplay.run("progress", scratch: root)
        #expect(progress.stage == "sending" && progress.sentBytes > 0 && progress.sentBytes < progress.totalBytes && progress.sentMembers < progress.members)
        let corrupt = try TransferReplay.run("corrupt", scratch: root)
        #expect(corrupt.stage == "refused" && corrupt.refusal == "entryDigestMismatch" && corrupt.refusalFamily == "content"
                && corrupt.refusalPath == "Dep.framework/Dep" && corrupt.sentBytes == 0 && corrupt.rows.isEmpty)
        let mismatch = try TransferReplay.run("mismatch", scratch: root)
        #expect(mismatch.stage == "refused" && mismatch.refusal == "candidateMismatch" && mismatch.refusalFamily == "candidate" && mismatch.sentBytes == 0)
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("package").path))
        #expect(throws: PreviewError.self) { try TransferReplay.run("bogus", scratch: root) }
        #expect(throws: PreviewError.self) { try TransferReplay.run("sent", scratch: URL(string: "relative")!) }
        // The export names no compilation or simulator claim.
        let json = String(decoding: try sent.json(), as: UTF8.self).lowercased()
        #expect(!json.contains("compil") && !json.contains("simulatorclaim") && json.contains("\"receiververified\" : false"))
        // A sender-level refusal reason names itself, not a Core rejection.
        let unreadable = TransferReplay.content(package: try TransferFixture.write(into: root), result: .failure(ProductRefusal(.unreadable)),
                                                progress: TransferProgress(stage: .refused, sentBytes: 0, totalBytes: 0, sentMembers: 0, members: 0))
        try? TransferFixture.remove(root.appendingPathComponent("package"))
        #expect(unreadable.refusal == "unreadable" && unreadable.refusalFamily == "unreadable" && unreadable.refusalPath == nil)
    }
    @Test func theLauncherAcceptsATransferFixtureOnlyOnItsOwnWithItsScratch() throws {
        let options = try PreviewOptions.parse(["--transfer-fixture", "corrupt", "--transfer-scratch", "/tmp/owned", "--capture", "/o.json",
                                                "--capture-format", "inspector-json"])
        #expect(options.transferFixture == "corrupt" && options.transferScratch?.path == "/tmp/owned" && options.captureFormat == .inspectorJSON)
        for args in [["--transfer-fixture", "corrupt"], ["--transfer-scratch", "/tmp/owned"], ["--transfer-fixture", "bogus", "--transfer-scratch", "/tmp/o"],
                     ["--transfer-fixture", "sent", "--transfer-scratch", "relative"], ["--transfer-fixture", "sent", "--transfer-scratch", "/"],
                     ["--transfer-fixture", "sent", "--transfer-scratch", "/a/../b"],
                     ["--transfer-fixture", "sent", "--transfer-scratch", "/o", "--fixture", "active"],
                     ["--transfer-fixture", "sent", "--transfer-scratch", "/o", "--service", "live"],
                     ["--transfer-fixture", "sent", "--transfer-scratch", "/o", "--observe", "live"],
                     ["--transfer-fixture", "sent", "--transfer-scratch", "/o", "--pairing-replay", "/p.json"],
                     ["--transfer-fixture", "sent", "--transfer-scratch", "/o", "--readiness-replay", "/p.json"]] {
            #expect(throws: (any Error).self) { try PreviewOptions.parse(args) }
        }
    }
    @Test func aCaptureWritesTheCardOrTheJSONItIsBuiltFrom() throws {
        let root = try scratch(); defer { try? FileManager.default.removeItem(at: root) }
        let content = try TransferReplay.run("sent", scratch: root)
        let png = root.appendingPathComponent("t.png"), json = root.appendingPathComponent("t.json")
        try NativeCapture.write(PreviewOptions.parse(["--transfer-fixture", "sent", "--transfer-scratch", "/o", "--capture", png.path]), transfer: content)
        try NativeCapture.write(PreviewOptions.parse(["--transfer-fixture", "sent", "--transfer-scratch", "/o", "--capture", json.path,
                                                      "--capture-format", "inspector-json"]), transfer: content)
        #expect(try Data(contentsOf: png).count > 10_000)
        #expect(try JSONDecoder.pairing.decode(TransferContent.self, from: Data(contentsOf: json)) == content)
        try NativeCapture.write(PreviewOptions.parse(["--transfer-fixture", "sent", "--transfer-scratch", "/o"]), transfer: content)
    }
    @Test func everyStageAndReasonLabelResolvesInFiveLocalesAndTheCardRendersInEach() throws {
        let root = try scratch(); defer { try? FileManager.default.removeItem(at: root) }
        var keys = ["Product transfer", "Transfer fixture is not gate or landing evidence.", "transfer.title", "transfer.overview", "transfer.note",
                    "transfer.product", "transfer.digests", "transfer.progress", "transfer.declared", "transfer.more", "transfer.nothing", "transfer.partial"]
        keys += ["verifying", "sending", "sent", "refused"].map { "transfer.stage." + $0 }
        let core: [ArtifactRejection] = [.invalidDigest, .unsupportedManifestVersion, .invalidManifest, .manifestDigestMismatch, .candidateMismatch,
            .planMismatch, .configurationMismatch, .partitionMismatch, .unsafePath, .duplicateEntry, .invalidEntry, .undeclaredPath, .escapingLink,
            .linkCycle, .linkAncestor, .missingEntry, .unverifiedEntry, .entryDigestMismatch, .entryMetadataMismatch, .unexpectedEntry,
            .environmentMismatch, .architectureMismatch, .xcodeMismatch, .runtimeMismatch, .modelMismatch, .verifierMismatch, .protocolMismatch,
            .workKindNotAllowed, .noSimulatorCapacity, .remotePointerUI, .remotePhysicalDevice, .relocationUnverified, .simulatorUIUnverified,
            .pathSensitivityUnverified, .hardwareUnverified, .proofDigestMismatch]
        var reasons = core.map { ProductRefusalReason.eligibility($0) }
        reasons += [.unreadable, .packageShape, .provenance, .signatureDeclaration, .forbiddenMember, .hardLinked, .tooLarge, .changedDuringSend, .transportFailed]
        keys += Set(reasons.map(\.family)).sorted().map { "transfer.reason." + $0 }
        #expect(Set(reasons.map(\.family)).count == 21)
        var renders: [Data] = []
        let scenarios = try ["sent", "corrupt"].map { try TransferReplay.run($0, scratch: root) }
        for language in ["en", "es", "de", "fr", "ja"] {
            for key in keys {
                #expect(PreviewStrings.bundle(language).localizedString(forKey: key, value: "MISSING", table: nil) != "MISSING", Comment(rawValue: language + " " + key))
            }
            for scenario in scenarios { #expect(try NativeCapture.png(CardContent.transfer(scenario), language: language).count > 10_000) }
            renders.append(try NativeCapture.png(CardContent.transfer(scenarios[0]), language: language))
        }
        #expect(Set(renders).count == 5)
        #expect(PreviewStrings.text("transfer.stage.sent", language: "de") == "Gesendet")
        #expect(PreviewStrings.text("transfer.progress", language: "ja").contains("%1$ld"))
    }
    @Test func theTransferPanelNamesTheStageThePartitionAndTheConcreteReasonForAssistiveTechnology() throws {
        let root = try scratch(); defer { try? FileManager.default.removeItem(at: root) }
        let corrupt = try TransferReplay.run("corrupt", scratch: root)
        let panel = TransferPanel(content: corrupt, language: "en")
        #expect(panel.refused && panel.reasonKey == "transfer.reason.content")
        #expect(panel.accessibilityText == "Refused, unit-residual, A member's content or mode no longer matches its declared hash, Dep.framework/Dep")
        #expect(TransferPanel(content: corrupt, language: "de").accessibilityText.hasPrefix("Abgelehnt, unit-residual"))
        let sent = TransferPanel(content: try TransferReplay.run("sent", scratch: root))
        #expect(!sent.refused && sent.reasonKey == nil && sent.accessibilityText == "Sent, unit-residual")
        // Many members truncate to a bounded list and say how many were left out.
        var many = try TransferReplay.run("sent", scratch: root)
        many.rows = (0..<20).map { .init(path: "payload/f\($0)", size: 1, digest: "abc") }
        #expect(try NativeCapture.png(CardContent.transfer(many)).count > 10_000)
        let wrapped = CardContent.transfer(corrupt)
        #expect(wrapped.transfer == corrupt && wrapped.jobCount == nil && wrapped.statusKey == "Unknown")
        // A part-way stop reads differently from a refusal before sending.
        var stopped = corrupt; stopped.sentBytes = 10; stopped.totalBytes = 100; stopped.refusalFamily = "transport"
        #expect(try NativeCapture.png(CardContent.transfer(stopped)).count > 10_000)
    }
}
