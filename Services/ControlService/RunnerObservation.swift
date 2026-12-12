import Darwin
import Foundation

/// The fields Control reads from a Lockkeeper observation v2. Additional fields and unfamiliar
/// runner, member or prose lane state words are left to the producer.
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

    struct Held: Codable, Equatable {
        let branch: String
        let behind: String
    }

    struct LastRed: Codable, Equatable {
        let batch: String
        let at: Double
        let failingTests: [String]
        let rejected: String?

        func age(at now: Double) -> Int {
            Int(exactly: max(0, now - at).rounded(.down)) ?? Int.max
        }
    }

    struct ProseLane: Codable, Equatable {
        let state: String
        let branch: String?
    }

    let schema: String
    let source: Source
    let authority: Authority
    let observedAt: Double
    let expiresAt: Double
    let membership: Membership
    let runner: Runner
    let batch: Batch?
    let waiting: [String]?
    let held: [Held]?
    let lastRed: LastRed?
    let proseLane: ProseLane?
    let items: [Item]
}

struct RunnerConfiguration: Equatable {
    let key: String
    let home: URL

    static func load(_ file: URL) throws -> [Self] {
        guard let entries = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [[String: String]] else {
            throw PreviewError.invalidArguments
        }
        var keys = Set<String>()
        return try entries.map { entry in
            guard entry.count == 2, let key = entry["key"], !key.isEmpty, keys.insert(key).inserted,
                  let home = entry["home"], home.hasPrefix("/"), !home.utf8.contains(0) else {
                throw PreviewError.invalidArguments
            }
            return Self(key: key, home: URL(fileURLWithPath: home, isDirectory: true))
        }
    }
}

struct RunnerObservation: Equatable {
    static let maxBytes = 1_048_576
    static let fileName = "queue-observation-v2.json"

    let owner: String
    let publication: RunnerPublication?
    let reason: String?
    let ageSeconds: Int?
    var readError: String? = nil
    var lastRedAgeSeconds: Int? = nil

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

    /// A live observation opens only the fixed publication under the configured directory.
    static func read(_ runner: RunnerConfiguration, clock: any PresentationClock) -> Self {
        let directory = open(runner.home.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard directory >= 0 else { return failed(runner.key, errno) }
        defer { _ = close(directory) }
        let descriptor = openat(directory, fileName, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { return failed(runner.key, errno) }
        let input = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? input.close() }
        var info = stat()
        guard fstat(descriptor, &info) == 0 else { return failed(runner.key, errno) }
        guard info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else { return failed(runner.key, EFTYPE) }
        guard info.st_size <= maxBytes else { return failed(runner.key, EFBIG) }
        do {
            var data = Data()
            while data.count <= maxBytes, let chunk = try input.read(upToCount: maxBytes + 1 - data.count), !chunk.isEmpty {
                data.append(chunk)
            }
            guard data.count <= maxBytes else { return failed(runner.key, EFBIG) }
            return decode(data, fallbackOwner: runner.key, configuredKey: runner.key, clock: clock)
        } catch {
            let failure = error as NSError
            let systemError = failure.domain == NSPOSIXErrorDomain ? failure : failure.userInfo[NSUnderlyingErrorKey] as? NSError
            let code = systemError.flatMap { $0.domain == NSPOSIXErrorDomain ? Int32(exactly: $0.code) : nil }
            return failed(runner.key, code ?? EIO)
        }
    }

    private static func failed(_ owner: String, _ code: Int32) -> Self {
        if code == ENOENT { return Self(owner: owner, publication: nil, reason: "publication_missing", ageSeconds: nil) }
        let name = switch code {
        case EACCES: "EACCES"
        case EFBIG: "EFBIG"
        case EFTYPE: "EFTYPE"
        case EIO: "EIO"
        case ELOOP: "ELOOP"
        case ENOTDIR: "ENOTDIR"
        case EPERM: "EPERM"
        default: "errno \(code)"
        }
        return Self(owner: owner, publication: nil, reason: "publication_unreadable", ageSeconds: nil, readError: name)
    }

    static func decode(_ data: Data, fallbackOwner: String, configuredKey: String? = nil,
                       clock: (any PresentationClock)? = nil) -> Self {
        guard data.count <= Self.maxBytes else {
            return Self(owner: fallbackOwner, publication: nil, reason: "publication_unreadable", ageSeconds: nil)
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let header = try? decoder.decode(Header.self, from: data) else {
            return Self(owner: fallbackOwner, publication: nil, reason: "malformed", ageSeconds: nil)
        }
        let sourceKey = header.source?.value?.key
        let owner = configuredKey ?? sourceKey.flatMap { $0.isEmpty ? nil : $0 } ?? fallbackOwner
        guard header.schema == RunnerPublication.schemaID else {
            return Self(owner: owner, publication: nil, reason: "unsupported_format", ageSeconds: nil)
        }
        if let configuredKey, let sourceKey, sourceKey != configuredKey {
            return Self(owner: owner, publication: nil, reason: "identity_mismatch", ageSeconds: nil)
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
        return Self(owner: owner, publication: publication, reason: reason, ageSeconds: ageSeconds,
                    lastRedAgeSeconds: publication.lastRed?.age(at: now))
    }
}
