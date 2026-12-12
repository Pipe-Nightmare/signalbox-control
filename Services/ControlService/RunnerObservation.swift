import Darwin
import Foundation

/// The fields Control reads from a Lockkeeper observation v2. Additional fields and unfamiliar
/// runner or member state words are left to the producer.
struct RunnerPublication: Decodable, Equatable {
    static let schemaID = "lockkeeper-observation/v2"

    struct Source: Decodable, Equatable {
        let key: String
        let version: String
    }

    struct Authority: Decodable, Equatable { let pid: Int32 }
    struct Runner: Decodable, Equatable { let state: String }

    struct Membership: Decodable, Equatable {
        let complete: Bool
        let observedAt: Double
        let refs: [String: String]
    }

    struct Item: Decodable, Equatable {
        let branch: String
        let submittedCommit: String
        let member: Bool
        let state: String
        let detail: String
        let position: Lenient<Int>?
    }

    struct Batch: Codable, Equatable {
        struct Gate: Codable, Equatable {
            let stage: String
            let startedAt: Double
            let elapsedSeconds: Double

            func seconds(publicationAge: Int?) -> Int {
                let elapsed = elapsedSeconds + Double(publicationAge ?? 0)
                return Int(exactly: max(0, elapsed).rounded(.down)) ?? Int.max
            }
        }

        let id: String
        let tier: String
        let members: [String]
        let base: String
        let tip: String
        let gate: Gate?
    }

    let schema: String
    let source: Source
    let authority: Authority
    let observedAt: Double
    let expiresAt: Double
    let membership: Membership
    let runner: Runner
    let batch: Batch?
    let items: [Item]
}

struct RunnerObservation: Equatable {
    static let maxBytes = 1_048_576

    let owner: String
    let publication: RunnerPublication?
    let reason: String?
    let ageSeconds: Int?

    private struct Header: Decodable {
        struct Source: Decodable, Equatable { let key: String }
        // Keep the source key if possible, even from a publication we cannot use.
        let schema: String
        let source: Lenient<Source>?
    }

    /// The replay clock is each publication's own observation time. A caller verifying freshness
    /// supplies a clock instead. Reading only opens the supplied regular file.
    static func read(_ file: URL, clock: (any PresentationClock)? = nil) -> Self {
        let descriptor = open(file.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else {
            let reason = errno == ENOENT ? "publication_missing" : "publication_unreadable"
            return Self(owner: file.path, publication: nil, reason: reason, ageSeconds: nil)
        }
        let input = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? input.close() }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              info.st_size <= Self.maxBytes,
              let data = try? input.read(upToCount: Self.maxBytes + 1) ?? Data() else {
            return Self(owner: file.path, publication: nil, reason: "publication_unreadable", ageSeconds: nil)
        }
        return decode(data, fallbackOwner: file.path, clock: clock)
    }

    static func decode(_ data: Data, fallbackOwner: String, clock: (any PresentationClock)? = nil) -> Self {
        guard data.count <= Self.maxBytes else {
            return Self(owner: fallbackOwner, publication: nil, reason: "publication_unreadable", ageSeconds: nil)
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let header = try? decoder.decode(Header.self, from: data) else {
            return Self(owner: fallbackOwner, publication: nil, reason: "malformed", ageSeconds: nil)
        }
        let sourceKey = header.source?.value?.key
        let owner = sourceKey.flatMap { $0.isEmpty ? nil : $0 } ?? fallbackOwner
        guard header.schema == RunnerPublication.schemaID else {
            return Self(owner: owner, publication: nil, reason: "unsupported_format", ageSeconds: nil)
        }
        guard let publication = try? decoder.decode(RunnerPublication.self, from: data),
              !publication.source.key.isEmpty else {
            return Self(owner: owner, publication: nil, reason: "malformed", ageSeconds: nil)
        }
        let now = clock?.now().timeIntervalSince1970 ?? publication.observedAt
        guard now >= publication.observedAt else {
            return Self(owner: owner, publication: nil, reason: "from_future", ageSeconds: nil)
        }
        let reason = now >= publication.expiresAt ? "expired" : nil
        let ageSeconds = Int(exactly: (now - publication.observedAt).rounded(.down))
        return Self(owner: owner, publication: publication, reason: reason, ageSeconds: ageSeconds)
    }
}
