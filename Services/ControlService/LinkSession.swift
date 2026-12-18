import Foundation
import Network
import SignalboxCore

// The working lanes of an approved Worker (S-22). After mutual TLS and its introduction, a Worker the
// owner approved opens `control` and then `bulk`; the listener answers both with one controller
// identity and hands the connections here. `control` carries the Worker's frames in and this Mac's
// heartbeats and snapshot requests out. `bulk` carries framed product chunks out and ordered evidence back. Every
// inbound frame goes through `PairingEndpoint.receive` and only then to the `WorkerRegistry`, so trust
// is read again for each one. The two lanes live and end together. A verified unit product adds a readiness
// context and a full snapshot request, never admission or work.

/// When heartbeats leave and trust is read again. The service uses a repeating timer; a test fires by hand.
protocol LinkTicker: AnyObject, Sendable {
    /// Calls `tick` on `queue` every `seconds`, the first time after `seconds`, until `cancel`.
    func start(every seconds: TimeInterval, on queue: DispatchQueue, _ tick: @escaping @Sendable () -> Void)
    func cancel()
}

final class TimerTicker: LinkTicker, @unchecked Sendable {
    private let lock = NSLock()
    private var timer: DispatchSourceTimer?
    func start(every seconds: TimeInterval, on queue: DispatchQueue, _ tick: @escaping @Sendable () -> Void) {
        let next = DispatchSource.makeTimerSource(queue: queue)
        next.schedule(deadline: .now() + seconds, repeating: seconds)
        next.setEventHandler(handler: tick)
        lock.lock(); let old = timer; timer = next; lock.unlock()
        old?.cancel()
        next.resume()
    }
    func cancel() {
        lock.lock(); let old = timer; timer = nil; lock.unlock()
        old?.cancel()
    }
    deinit { timer?.cancel() }
}

enum DeliveryEvent: Equatable, Sendable {
    case sending(Int, total: Int)
    case sent
    case delivered(ProductAcknowledgement)
    case refused
}

/// One paired Worker's current share of a Studio run, as its own authenticated link carries it (S-124). It names the attempt
/// exactly (machine by host, run, partition and generation), the phase the dispatcher has observed, the project and kind of
/// work, and how long ago Core assigned it on this Mac's monotonic clock. The phases are the dispatcher's own: waiting for the
/// Worker's admission, granted, returning evidence (the evidence offer is when `.started` is observed, so this never dates
/// test execution), and completed once a result was collected. Public values only.
struct WorkerAssignment: Codable, Equatable, Sendable {
    enum Phase: String, Codable, CaseIterable, Sendable {
        case waitingAdmission, granted, returningEvidence, completed
        /// Whether the phase is current work. A completion is not.
        var isCurrent: Bool { self != .completed }
    }
    /// The Worker's host as its card names it: the first eight characters of its installation ID.
    let host: String
    /// The run's ID, lowercased.
    let run: String
    let partition: String
    let generation: UInt64
    /// A `Phase` raw value. Kept as text so a phase this app does not know is read as no assignment, not as a decode failure.
    let phase: String
    /// The gate's repository key: the project the work is for.
    let project: String
    /// A `WorkKind` raw value.
    let kind: String
    /// Seconds since Core assigned this attempt, on this Mac's monotonic clock. Nil once it is completed.
    let ageSeconds: Int?
    /// The phase, where this app knows it.
    var known: Phase? { Phase(rawValue: phase) }
}

final class LinkSessions: @unchecked Sendable {
    struct Limits: Equatable, Sendable {
        /// A Worker drops its link when nothing arrives on `control` for 30 seconds. A heartbeat leaves this often.
        var heartbeatSeconds: TimeInterval = 10
        /// A Worker reports at least every 10 seconds. One heard nothing from for this long is treated
        /// as gone and its lanes are closed, so a sleeping Mac's card never goes on reading linked.
        var silenceSeconds: TimeInterval = 30
    }
    /// Whether a working lane's introduction is answered.
    enum Admission: Equatable {
        case served
        /// Not an approved Worker with this key and this name. The endpoint has logged the reason.
        case unapproved(PairingRejection)
        case refused(LinkRefusal)
    }
    private final class Link {
        let peer: PresentedWorker
        let control: NWConnection
        let session: ProductSession
        var presented = false
        var delivery: Delivery?
        var acknowledged: ProductAcknowledgement?
        var unit: (endpoint: PairedUnitEndpoint, run: UnitRun)?
        var intake: EvidenceIntake?
        var bulk: NWConnection?
        var heartbeats: UInt64 = 0
        /// When the last whole frame arrived, on the injected monotonic clock.
        var heardAt: UInt64
        init(peer: PresentedWorker, control: NWConnection, heardAt: UInt64, controller: ControllerIdentity) {
            self.peer = peer; self.control = control; self.heardAt = heardAt
            session = ProductSession(controller: controller, presentationID: UUID(), worker: peer.machine)
        }
    }

    private let endpoint: PairingEndpoint
    let registry: WorkerRegistry
    private let clock: any MonotonicClock
    let limits: Limits
    private let ticker: any LinkTicker
    // Touched only on the listener's queue, which every connection here was started on.
    private var links: [String: Link] = [:]
    /// That queue, once `begin` named it: the one read from outside it (`assignments`) goes there.
    private let reading = NSLock()
    private var readQueue: DispatchQueue?

    init(endpoint: PairingEndpoint, registry: WorkerRegistry, clock: any MonotonicClock, limits: Limits = Limits(),
         ticker: any LinkTicker = TimerTicker()) {
        self.endpoint = endpoint; self.registry = registry; self.clock = clock; self.limits = limits; self.ticker = ticker
    }
    deinit { ticker.cancel() }
    private static func key(_ peer: PresentedWorker) -> String { peer.machine.installationID.uuidString.lowercased() }
    private func holds(_ link: Link) -> Bool { links[Self.key(link.peer)] === link }

    /// Starts the interval at which heartbeats leave and every linked Worker's approval is read again.
    func begin(on queue: DispatchQueue) {
        reading.lock(); readQueue = queue; reading.unlock()
        ticker.start(every: limits.heartbeatSeconds, on: queue) { [weak self] in self?.beat() }
    }
    /// Closes every lane. Each Worker's card keeps its last report and reads link lost.
    func end() {
        ticker.cancel()
        Array(links.values).forEach(drop)
    }

    // MARK: Opening

    /// Decides a `control` or `bulk` introduction before anything is sent back. Only an approved Worker
    /// whose certificate key and named identity match its record is answered, and `bulk` only beside
    /// that Worker's open `control`, which a Worker always opens first.
    func admit(_ lane: String, _ peer: PresentedWorker) -> Admission {
        if let reason = endpoint.establish(peer) { return .unapproved(reason) }
        if lane != LinkWire.control, links[Self.key(peer)] == nil { return .refused(.laneOrder) }
        return .served
    }

    /// Takes over a connection whose introduction was just answered.
    func open(_ lane: String, _ connection: NWConnection, for peer: PresentedWorker, controller: ControllerIdentity) {
        let key = Self.key(peer)
        if lane == LinkWire.control {
            // The Worker dialled again, as it does five seconds after an interruption: the new lanes replace the old.
            let old = links[key]
            let link = Link(peer: peer, control: connection, heardAt: clock.nowNanoseconds(), controller: controller)
            links[key] = link
            if let old { close(old) }
            registry.linked(peer.machine, true)
            watch(connection, link)
            read(link)
            // A Worker this Mac has heard before is asked for a full report at once, not at its next interval.
            if !sendContext(link) { ask(link) }
        } else {
            guard let link = links[key] else { connection.cancel(); return }
            guard link.delivery == nil, link.unit == nil, link.peer == peer else { connection.cancel(); return }
            let old = link.bulk
            link.bulk = connection
            old?.cancel()
            watch(connection, link)
            hold(connection, link)
        }
    }

    private func watch(_ connection: NWConnection, _ link: Link) {
        connection.stateUpdateHandler = { [weak self, weak link] state in
            switch state {
            case .failed, .cancelled:
                guard let self, let link, link.control === connection || link.bulk === connection else { return }
                self.drop(link)
            default: break
            }
        }
    }

    // MARK: Closing

    /// Ends both of a Worker's lanes, once. Its card keeps the last report and says the link is lost.
    private func drop(_ link: Link) {
        guard holds(link) else { return }
        links[Self.key(link.peer)] = nil
        close(link)
        registry.linked(link.peer.machine, false)
    }
    private func close(_ link: Link) {
        link.unit?.run.dispatcher.lost(link.peer.machine)
        link.intake = nil
        link.unit = nil
        let interrupted = link.delivery
        link.delivery = nil
        interrupted?.report(.refused)
        link.control.cancel()
        link.bulk?.cancel()
    }

    // MARK: Inbound

    /// Reads one frame: the header first, so an oversized one is refused before any of it is read.
    private func read(_ link: Link) {
        let connection = link.control
        connection.receive(minimumIncompleteLength: 4, maximumLength: 4) { [weak self] header, _, _, _ in
            guard let self, self.holds(link) else { return }
            guard let header, header.count == 4 else { self.drop(link); return }
            let count: Int
            do { count = try ControlFrameCodec.payloadLength(header: header) }
            catch {
                // Without the frame's bytes the lane cannot find the next one, so it ends here.
                let reason = PairingRejection.frame(error as? FrameRejection ?? .malformed)
                self.endpoint.note(PairingEvent(host: link.peer.host, outcome: reason.code, operation: nil, messageKey: reason.messageKey))
                self.drop(link)
                return
            }
            connection.receive(minimumIncompleteLength: count, maximumLength: count) { [weak self] payload, _, _, _ in
                guard let self, self.holds(link) else { return }
                guard let payload, payload.count == count else { self.drop(link); return }
                self.take(header + payload, from: link)
                if self.holds(link) { self.read(link) }
            }
        }
    }

    private func take(_ bytes: Data, from link: Link) {
        link.heardAt = clock.nowNanoseconds()
        var outcome = endpoint.receive(bytes, from: link.peer)
        if case .failure(.noSession) = outcome, endpoint.establish(link.peer) == nil {
            // A refused caller that named this Worker took the endpoint's pin with it. This lane is
            // still the approved key's, so it is pinned again and the frame is judged once more.
            outcome = endpoint.receive(bytes, from: link.peer)
        }
        switch outcome {
        case .failure(let reason):
            switch reason {
            case .replayed:
                // The endpoint checked trust again. Only the byte-identical offer
                // can repeat its checkpoint. Never collect the receipt twice.
                if link.intake?.request == bytes { acknowledge(link) }
            // The Worker is no longer one this Mac answers: both lanes close.
            case .unpaired, .pendingApproval, .revoked, .identityMismatch, .pinMismatch, .noSession: drop(link)
            // The frame is refused and logged by the endpoint; the lane goes on.
            default: break
            }
        case .success(let frame):
            link.unit?.run.dispatcher.contact(link.peer.machine)
            if case .evidenceOffer = frame.operation {
                if let intake = link.intake {
                    guard intake.request == bytes else { drop(link); return }
                } else {
                    guard let unit = link.unit, let order = unit.endpoint.sentOrder else { drop(link); return }
                    do {
                        let job = unit.endpoint.job
                        let assignment = unit.run.assignment
                        link.intake = try EvidenceIntake(request: bytes, order: order, assignment: assignment,
                            environment: job.package.manifest.environment, root: job.gate.evidenceRoot)
                        try unit.run.dispatcher.observe(.started, attempt: assignment.identity, from: assignment.owner).get()
                    } catch { drop(link); return }
                }
                acknowledge(link)
                return
            }
            if case .attemptRefused(let report) = frame.operation {
                // The Worker ended the ordered attempt before any test ran (B-27). Only this link's own order counts;
                // its attempt ends now, and the link stops renewing it and may take the next unit.
                guard let unit = link.unit, link.intake == nil, let order = unit.endpoint.sentOrder,
                      order.requestID == report.orderID, order.value.binding.attempt == report.attempt else { return }
                let assignment = unit.run.assignment
                if case .success = unit.run.dispatcher.refused(report, from: assignment.owner) { link.unit = nil }
                return
            }
            if case .admissionResponse = frame.operation {
                guard let unit = link.unit else { return }
                do { try unit.endpoint.receive(frame, run: unit.run) }
                catch { drop(link) }
                return
            }
            if case .productAcknowledgement(let acknowledgement) = frame.operation {
                guard let delivery = link.delivery else { return }
                // This endpoint always streams the package. Cache-only negotiation
                // requires a separate offer with no bytes in flight.
                guard acknowledgement.source == .received,
                      let receipt = try? delivery.transfer.confirm(bytes, from: link.session) else {
                    drop(link)
                    return
                }
                // The reply can arrive before Network reports the last write complete.
                delivery.receipt = receipt
                complete(link, delivery)
                return
            }
            record(frame, from: link)
        }
    }

    private func record(_ frame: ControlFrame, from link: Link) {
        switch registry.receive(frame, from: link.peer) {
        case .rejected(let reason):
            endpoint.note(reason.event(host: link.peer.host))
            // Core's remedy for a report out of order is a full one. One request is out at a time.
            if reason == .eventRejected, !registry.awaitsSnapshot(from: link.peer.machine) { ask(link) }
        case .recorded:
            // First report supplies the source. A product may already be waiting.
            sendContext(link)
        default: break
        }
    }

    private func acknowledge(_ link: Link) {
        guard let unit = link.unit, let intake = link.intake, endpoint.establish(link.peer) == nil,
              let reply = try? intake.checkpoint(session: link.session, run: unit.run) else { drop(link); return }
        send(.evidenceAcknowledgement(reply), version: ProtocolVersion(minor: 6), on: link)
    }

    /// Read the first byte separately to refuse unsolicited traffic immediately.
    /// After the offer reply, each bounded record advances one stream only.
    private func hold(_ connection: NWConnection, _ link: Link) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1) { [weak self] data, _, _, _ in
            guard let self, self.holds(link), link.bulk === connection else { return }
            guard let data, data.count == 1 else { self.drop(link); return }
            guard let intake = link.intake, !intake.published else {
                self.endpoint.note(LinkRefusal.bulkNotServed.event(host: link.peer.host))
                self.drop(link)
                return
            }
            connection.receive(minimumIncompleteLength: 3, maximumLength: 3) { [weak self] tail, _, _, _ in
                guard let self, self.holds(link), link.bulk === connection else { return }
                guard let tail, tail.count == 3 else { self.drop(link); return }
                let count = LinkWire.count(header: data + tail)
                guard (1...ProductTransfer.maximumChunkBytes).contains(count) else { self.drop(link); return }
                connection.receive(minimumIncompleteLength: count, maximumLength: count) { [weak self] bytes, _, _, _ in
                    guard let self, self.holds(link), link.bulk === connection else { return }
                    guard let bytes, bytes.count == count, self.endpoint.establish(link.peer) == nil else {
                        self.drop(link)
                        return
                    }
                    do { try intake.append(bytes, session: link.session) }
                    catch { self.drop(link); return }
                    self.acknowledge(link)
                    if self.holds(link) { self.hold(connection, link) }
                }
            }
        }
    }

    // MARK: Paired product transfer

    private final class Delivery {
        var transfer: ProductTransfer
        var receipt: ProductAcknowledgement?
        var sent = false
        var advancedAt: UInt64
        let report: @Sendable (DeliveryEvent) -> Void

        init(transfer: ProductTransfer, now: UInt64, report: @escaping @Sendable (DeliveryEvent) -> Void) {
            self.transfer = transfer; advancedAt = now; self.report = report
        }
    }

    /// One offer owns the bulk stream until a matching reply or disconnection.
    /// Never queue an entire package in Network, or block the control lane waiting for it.
    func deliver(_ package: PairedPackage, to worker: MachineIdentity,
                 report: @escaping @Sendable (DeliveryEvent) -> Void) {
        guard let link = links[worker.installationID.uuidString.lowercased()], link.delivery == nil,
              link.unit == nil, link.bulk != nil, endpoint.establish(link.peer) == nil,
              let offer = try? package.offer(on: link.session),
              let transfer = try? ProductTransfer(request: offer, session: link.session)
        else { report(.refused); return }
        let delivery = Delivery(transfer: transfer, now: clock.nowNanoseconds(), report: report)
        link.acknowledged = nil
        link.delivery = delivery
        if !link.presented {
            send(.presentController(link.session.controller), id: link.session.presentationID,
                 version: ProtocolVersion(minor: 3), on: link)
            link.presented = true
        }
        link.control.send(content: offer, completion: .contentProcessed { [weak self] error in
            guard let self, link.delivery === delivery else { return }
            guard error == nil else { self.drop(link); return }
            self.write(package, on: link, delivery: delivery)
        })
    }

    private func write(_ package: PairedPackage, on link: Link, delivery: Delivery) {
        let offset = Int(delivery.transfer.offset)
        delivery.advancedAt = clock.nowNanoseconds()
        delivery.report(.sending(offset, total: package.bytes.count))
        if offset == package.bytes.count {
            delivery.sent = true
            delivery.report(.sent)
            complete(link, delivery)
            return
        }
        let chunk = package.bytes.subdata(in: offset..<min(package.bytes.count, offset + package.chunkBytes))
        do { try delivery.transfer.append(at: UInt64(offset), bytes: chunk) }
        catch { drop(link); return }
        link.bulk?.send(content: LinkWire.framed(chunk), completion: .contentProcessed { [weak self] error in
            guard let self, link.delivery === delivery else { return }
            guard error == nil else { self.drop(link); return }
            self.write(package, on: link, delivery: delivery)
        })
    }

    private func complete(_ link: Link, _ delivery: Delivery) {
        guard delivery.sent, let receipt = delivery.receipt else { return }
        link.delivery = nil
        link.acknowledged = receipt
        delivery.report(.delivered(receipt))
    }

    /// The owner is done with this run, however it ended (B-34). Until now nothing but a dropped link let a unit go, so
    /// a link that had carried one unit went on journaling the Worker's contact into that finished run and refused
    /// every later product for the Worker as `deliveryFailed`. Only the link carrying this run's own dispatcher lets go.
    func release(_ run: UnitRun) {
        for link in links.values where link.unit?.run.dispatcher === run.dispatcher {
            link.unit = nil
            link.intake = nil
        }
    }

    /// Each linked Worker's current share of a run, for the board (S-124). Read on the listener's queue from any other, never
    /// from it. A read only: it sends nothing, renews nothing, journals nothing and opens nothing. Only a link this listener
    /// still holds, heard from within its silence limit, carrying a unit whose attempt is owned by that same machine and that
    /// the run's dispatcher still holds as its current generation, gives one. A dropped or silent link gives none.
    func assignments() -> [WorkerAssignment] {
        reading.lock(); let queue = readQueue; reading.unlock()
        guard let queue else { return [] }
        return queue.sync { carried() }
    }
    private func carried() -> [WorkerAssignment] {
        let now = clock.nowNanoseconds(), quiet = UInt64(limits.silenceSeconds * 1_000_000_000)
        return links.values.compactMap { link -> WorkerAssignment? in
            guard holds(link), let unit = link.unit, now < link.heardAt || now - link.heardAt < quiet else { return nil }
            let assignment = unit.run.assignment, identity = assignment.identity
            guard assignment.owner.machine == link.peer.machine, let activity = unit.run.dispatcher.activity(of: assignment) else { return nil }
            let job = unit.endpoint.job
            return WorkerAssignment(host: String(Self.key(link.peer).prefix(8)), run: identity.run.runID.uuidString.lowercased(),
                                    partition: identity.partitionID, generation: identity.generation, phase: activity.phase.rawValue,
                                    project: job.gate.repositoryKey, kind: job.carve.kind.rawValue,
                                    ageSeconds: activity.ageNanoseconds.map { Int($0 / 1_000_000_000) })
        }.sorted { ($0.host, $0.run) < ($1.host, $1.run) }
    }

    /// Whether a Worker's link still carries a unit: while it does, no other product is offered to that Worker.
    func carriesUnit(for worker: MachineIdentity) -> Bool {
        links[worker.installationID.uuidString.lowercased()]?.unit != nil
    }

    /// Consume a confirmed offer once, on the exact paired connection that received it.
    func assign(_ job: UnitJob, receipt: ProductAcknowledgement, policy: any RemoteOptInSource,
                pending: PendingUnit? = nil) throws -> UnitRun {
        let worker = job.owner.machine
        guard let link = links[worker.installationID.uuidString.lowercased()], link.unit == nil,
              link.session == receipt.session, link.session.controller == job.gate.run.controller,
              link.acknowledged == receipt, receipt.manifestDigest == job.package.evidence.manifestDigest,
              endpoint.establish(link.peer) == nil else { throw DispatchRefusal.deliveryFailed }
        let residual = try job.validate()
        let (enrollment, target) = try job.authorize(registry, policy: policy)
        let digest = receipt.manifestDigest
        let paired = PairedUnitEndpoint(job, receipt: receipt, clock: clock) { [weak self, weak link] frame in
            guard let self, let link, self.holds(link) else { throw DispatchRefusal.deliveryFailed }
            if case .unitOrder = frame.operation {
                // A reservation may have waited for a long time. Do not demand a
                // free slot again after admission, but recheck the grant and product.
                let request = RemoteOptInRequest(repositoryKey: job.gate.repositoryKey, worker: worker,
                    workKind: job.carve.kind, candidateTree: job.gate.candidateTree,
                    capabilities: self.registry.readiness(of: worker).capabilities)
                guard self.registry.prepared(digest), RemoteOptInPolicy.evaluate(request, source: policy).optedIn
                else { throw DispatchRefusal.repositoryDisabled }
            }
            let bytes = try ControlFrameCodec.encode(frame)
            link.control.send(content: bytes, completion: .contentProcessed { [weak self] error in
                if error != nil { self?.drop(link) }
            })
        }
        let planned = PlannedPartition(manifest: job.package.manifest, digest: receipt.manifestDigest)
        let dispatcher: PartitionDispatcher
        let assigned: PartitionAssignment
        if let pending {
            dispatcher = pending.recovery.dispatcher
            dispatcher.setEnrollment(enrollment)
            pending.recovery.heard(worker)
            try pending.recovery.reconcile(worker).get()
            assigned = try dispatcher.dispatch(planned, to: target, via: paired).get()
        } else {
            dispatcher = try PartitionDispatcher(run: job.gate.run, enrollment: enrollment,
                clock: clock, endpoint: paired, journal: job.journal)
            dispatcher.contact(worker)
            assigned = try dispatcher.dispatch(planned, to: target).get()
        }
        let run = UnitRun(dispatcher: dispatcher, residual: residual,
                          collector: ResultCollector(job: job, assignment: assigned.assignment), assignment: assigned.assignment)
        link.acknowledged = nil
        link.unit = (paired, run)
        let count = job.package.bytes.count
        try dispatcher.observe(.transfer(sent: count, total: count), attempt: run.assignment.identity, from: job.owner).get()
        return run
    }

    // MARK: Outbound

    /// One interval: each linked Worker's approval is read again from the store, a silent one is let go,
    /// and the rest are sent the next heartbeat.
    func beat() {
        let quiet = UInt64(limits.silenceSeconds * 1_000_000_000)
        for link in Array(links.values) {
            // Revoked here or by another process: the endpoint logs why and both lanes close.
            if endpoint.establish(link.peer) != nil { drop(link); continue }
            let now = clock.nowNanoseconds()
            let lastProgress = min(link.heardAt, link.delivery?.advancedAt ?? link.heardAt)
            if now >= lastProgress, now - lastProgress >= quiet {
                endpoint.note(LinkRefusal.silent.event(host: link.peer.host))
                drop(link)
                continue
            }
            // A new or withdrawn product invalidates readiness immediately in the registry.
            // Deliver the change on this authenticated queue even if the Worker is idle.
            sendContext(link)
            if let unit = link.unit, link.intake?.published != true {
                do { try unit.endpoint.beat(unit.run) }
                catch { drop(link); continue }
            }
            link.heartbeats += 1
            send(.heartbeat(sequence: link.heartbeats), on: link)
        }
    }

    @discardableResult private func sendContext(_ link: Link) -> Bool {
        guard let context = registry.takeContext(for: link.peer.machine) else { return false }
        send(.readinessContext(context), version: ProtocolVersion(major: 1, minor: 1), on: link)
        if context.requirements != nil { ask(link) }
        return true
    }

    /// Asks for a full report, naming the source the Worker's own reports named. Before its first
    /// report there is no source to name and nothing is asked.
    private func ask(_ link: Link) {
        let id = UUID()
        guard let source = registry.snapshotRequest(to: link.peer.machine, requestID: id) else { return }
        send(.requestSnapshot(source), id: id, on: link)
    }

    private func send(_ operation: ControlOperation, id: UUID = UUID(), version: ProtocolVersion = ProtocolVersion(), on link: Link) {
        guard let bytes = try? ControlFrameCodec.encode(ControlFrame(version: version, requestID: id, operation: operation)) else { return }
        link.control.send(content: bytes, completion: .contentProcessed { [weak self] error in
            if error != nil { self?.drop(link) }
        })
    }
}
