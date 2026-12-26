@preconcurrency import CoreBluetooth
import BandKit
import BandSync
import Foundation
import os

/// Why a drain started, for the log. Only `manual` skips the backoff.
enum DrainReason: String, Sendable {
    case connect, foreground, refresh, wake, retry, manual
}

/// The Bluetooth side of the app: pairing, the all-day connection to the
/// paired band, and its drains. Runs on its own serial queue, which is also
/// CoreBluetooth's, so every callback runs on the actor in the order it
/// arrived and CoreBluetooth objects never leave the queue.
///
/// A drain's batches are saved on this queue, synchronously, before their
/// acknowledgement is written (`SyncDriver` holds the order). Uploads run
/// beside it and never block a drain.
///
/// Live heart rate and drains take turns: the band streams only between
/// drains. While it's wanted, drains of its own (connect, wake, retry) wait
/// until it's let go; a manual one turns it off, drains, and turns it back
/// on. A drain's stall check counts every frame, so a band streaming live
/// packets would hide a drain that stopped.
actor BandCentral {
    nonisolated let queue = DispatchSerialQueue(label: "net.domestique.band")
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    /// Every change, for `BandModel`. Only the newest is kept.
    nonisolated let snapshots: AsyncStream<BandSnapshot>
    private nonisolated let sink: AsyncStream<BandSnapshot>.Continuation
    /// Live heart rate, about once a second while `setLiveHR(true)` holds
    /// and the band is between drains. Only the newest is kept.
    nonisolated let liveHR: AsyncStream<RealtimeHR>
    private nonisolated let liveSink: AsyncStream<RealtimeHR>.Continuation

    let store: FrameStore
    let uploader: Uploader

    private var central: CBCentralManager?
    private var delegate: CentralDelegate?
    private var peripheral: CBPeripheral?
    private var command: CBCharacteristic?
    private var notifying: Set<Channel> = []
    private var driver: SyncDriver?
    /// Bands seen in this scan, by identifier.
    private var discovered: [UUID: CBPeripheral] = [:]
    private var wantScan = false
    /// The band was already connected when it reached ready (a restore), so
    /// it drains only if the last drain is old.
    private var wake = false
    /// Bumped by every drain, so an older drain's stall timer stops.
    private var drainID = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []
    /// Failed drains and connection setups in a row. Until it allows, the
    /// band stays connected but doesn't drain on its own, and a failed setup
    /// waits before reconnecting.
    private var backoff = Backoff()
    /// Bumped by every held-off drain or reconnect, so an older one's timer stops.
    private var retryID = 0
    /// The last disconnect was ours, after a failed setup: reconnect after the backoff.
    private var holdReconnect = false
    /// A reconnect is waiting for the backoff. "Sync now" brings it forward.
    private var reconnectHeld = false
    /// "Sync now" came while the band wasn't ready: drain when it is.
    private var manualWanted = false
    private var uploads = 0
    private var snap = BandSnapshot()

    /// The session screen wants live heart rate.
    private var liveWanted = false
    /// The band streams it, as far as we know: the last toggle it answered.
    private var liveOn = false
    /// A toggle written and not yet answered.
    private var liveSending: Bool?
    /// A toggle failed on this connection: don't try again until the next.
    private var liveFailed = false
    private var liveSeq: UInt8 = 0
    private var liveReassembler: Reassembler?
    /// A drain waiting for live heart rate to stop. A manual one turns it
    /// off; the others wait for it to be let go.
    private var heldDrain: DrainReason?
    /// Whose each write in flight is, oldest first. Responses to writes on
    /// one characteristic come back in the order they were sent.
    private var writeOwners: [WriteOwner] = []

    private enum WriteOwner { case sync, live(Bool) }

    private static let log = Logger(subsystem: "net.domestique.app", category: "band")
    private static let lastSyncKey = "band.lastSync"
    private static let lastDrainKey = "band.lastDrain"
    /// Set when the band is told to stream, cleared when it answers "off":
    /// a band left streaming by a crash or a dropped link is turned off at
    /// the next connect.
    private static let liveMaybeOnKey = "band.liveMaybeOn"
    /// A background wake drains only if the last drain began longer ago than this.
    private static let wakeInterval: TimeInterval = 30 * 60
    private static let stallCheck: TimeInterval = 10
    private static let services = [Gen.four, .five].map { CBUUID(string: $0.serviceUUID) }

    init(store: FrameStore, uploader: Uploader) {
        self.store = store
        self.uploader = uploader
        (snapshots, sink) = AsyncStream.makeStream(of: BandSnapshot.self, bufferingPolicy: .bufferingNewest(1))
        (liveHR, liveSink) = AsyncStream.makeStream(of: RealtimeHR.self, bufferingPolicy: .bufferingNewest(1))
        snap.paired = PairedBand.load()
        snap.lastSync = UserDefaults.standard.object(forKey: Self.lastSyncKey) as? Date
    }

    /// Makes the central manager before returning. Call from
    /// `application(_:didFinishLaunchingWithOptions:)`, so iOS can hand a
    /// restored connection to it.
    nonisolated func startNow() {
        queue.sync { onQueue { $0.start() } }
    }

    /// Runs `body` on the actor. Only from code already on `queue`:
    /// CoreBluetooth callbacks and timers.
    nonisolated func onQueue<T: Sendable>(_ body: (isolated BandCentral) -> T) -> T {
        dispatchPrecondition(condition: .onQueue(queue))
        return assumeIsolated(body)
    }

    private func start() {
        guard central == nil else { return }
        let d = CentralDelegate(owner: self)
        delegate = d
        central = CBCentralManager(delegate: d, queue: queue, options: [
            CBCentralManagerOptionRestoreIdentifierKey: "net.domestique.band.central",
            CBCentralManagerOptionShowPowerAlertKey: true,
        ])
        snap.pending = store.counts().pending
        publish()
    }

    // MARK: Pairing

    /// Looks for bands nearby until `stopScan`. Waits for Bluetooth if it
    /// isn't on yet.
    func scan() {
        wantScan = true
        discovered = [:]
        snap.found = []
        guard let central, central.state == .poweredOn else { publish(); return }
        central.scanForPeripherals(withServices: Self.services)
        snap.scanning = true
        publish()
    }

    func stopScan() {
        wantScan = false
        if snap.scanning { central?.stopScan() }
        snap.scanning = false
        publish()
    }

    /// Keeps a band found in this scan and connects to it, in place of any
    /// band paired before.
    func pair(_ id: UUID) {
        guard let p = discovered[id], let found = snap.found.first(where: { $0.id == id }) else { return }
        stopScan()
        if let old = peripheral {
            peripheral = nil
            central?.cancelPeripheralConnection(old)
        }
        linkLost()
        driver = nil
        resetBackoff()
        let band = PairedBand(id: p.identifier, gen: found.gen, name: found.name)
        PairedBand.save(band)
        snap.paired = band
        snap.error = nil
        peripheral = p
        connectPaired()
        publish()
    }

    /// Drops the connection and the pairing.
    func forget() {
        if let p = peripheral {
            peripheral = nil
            central?.cancelPeripheralConnection(p)
        }
        linkLost()
        driver = nil
        resetBackoff()
        PairedBand.save(nil)
        UserDefaults.standard.removeObject(forKey: Self.lastSyncKey)
        snap.paired = nil
        snap.lastSync = nil
        snap.error = nil
        publish()
    }

    // MARK: Sync

    /// Drains the band if it's connected, waits for the drain to end, then
    /// uploads.
    func sync(_ reason: DrainReason) async {
        await drain(reason)
        await upload()
    }

    /// Drains the band if it's connected and waits for the drain to end.
    /// Returns at once if no drain starts.
    func drain(_ reason: DrainReason) async {
        if reason == .manual, snap.connection != .ready, snap.connection != .draining {
            wantManualDrain()
            return
        }
        if snap.connection != .draining {
            guard beginDrain(reason) else { return }
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    /// Uploads what's waiting. Runs as a background task, so a sync that
    /// wakes the app in the background can finish its upload.
    func upload() async {
        uploads += 1
        snap.uploading = true
        publish()
        let report = await BackgroundTime.run("Upload band data") { [uploader] in await uploader.run() }
        uploads -= 1
        snap.uploading = uploads > 0
        if let f = report.failure {
            Self.log.error("upload stopped: \(String(describing: f), privacy: .public)")
            snap.upload = .failed(f.message)
        } else {
            snap.upload = .ok(batches: report.batches, at: Date())
        }
        snap.pending = store.counts().pending
        publish()
    }

    private func kickUpload() {
        Task { await upload() }
    }

    @discardableResult
    private func beginDrain(_ reason: DrainReason) -> Bool {
        guard snap.connection == .ready else { return false }
        guard reason == .manual || backoff.allows(Date()) else {
            Self.log.info("drain held off: \(reason.rawValue, privacy: .public)")
            return false
        }
        if liveOn || liveSending != nil || (liveUsable && reason != .manual) {
            return holdForLive(reason)
        }
        guard let first = driver?.begin(now: Date()) else { return false }
        Self.log.info("drain: \(reason.rawValue, privacy: .public)")
        UserDefaults.standard.set(Date(), forKey: Self.lastDrainKey)
        snap.connection = .draining
        drainID += 1
        write(first)
        scheduleStallCheck(drainID)
        publish()
        return true
    }

    /// "Sync now" while the band isn't ready: drain once it is, and if a
    /// reconnect is waiting out the backoff, reconnect now. Doesn't wait for
    /// the drain, since the band may be out of range.
    private func wantManualDrain() {
        guard snap.paired != nil else { return }
        manualWanted = true
        if reconnectHeld {
            Self.log.info("reconnect brought forward: manual")
            reconnectHeld = false
            retryID += 1 // the held reconnect's timer stops
            connectPaired()
        }
        publish()
    }

    /// Drains if the last drain began more than 30 minutes ago. For wakes
    /// that aren't a fresh connection.
    private func drainIfDue() {
        let last = UserDefaults.standard.object(forKey: Self.lastDrainKey) as? Date ?? .distantPast
        guard Date().timeIntervalSince(last) > Self.wakeInterval else { return }
        beginDrain(.wake)
    }

    private func apply(_ out: SyncDriver.Output) {
        switch out {
        case .none:
            break
        case let .write(d):
            write(d)
        case let .done(last):
            if let last { write(last) }
            let now = Date()
            UserDefaults.standard.set(now, forKey: Self.lastSyncKey)
            snap.lastSync = now
            snap.error = nil
            resetBackoff()
            endDrain()
            kickUpload()
        case let .failed(why):
            failDrain(why)
        }
    }

    /// Stops a drain that went wrong and reconnects; the band sends the
    /// unacknowledged batch again. The next drain waits for the backoff.
    private func failDrain(_ why: String) {
        Self.log.error("drain failed: \(why, privacy: .public)")
        snap.error = "The last sync stopped part way. It picks up from there next time."
        snap.retryAt = backoff.fail(now: Date())
        endDrain()
        if let p = peripheral { central?.cancelPeripheralConnection(p) }
    }

    /// Finding the band's service or characteristics went wrong: drops the
    /// link, and reconnects once the backoff has passed.
    private func failSetup(_ p: CBPeripheral, _ message: String) {
        Self.log.error("setup failed: \(message, privacy: .public)")
        snap.error = message
        snap.retryAt = backoff.fail(now: Date())
        holdReconnect = true
        central?.cancelPeripheralConnection(p)
        publish()
    }

    /// Drains once the backoff has passed, if the band is still ready then.
    private func drainAfterBackoff() {
        afterBackoff { me in
            if me.backoff.allows(Date()) {
                me.beginDrain(.retry)
            } else {
                me.drainAfterBackoff() // the timer beat the clock by a hair
            }
        }
    }

    private func resetBackoff() {
        backoff.reset()
        retryID += 1
        holdReconnect = false
        reconnectHeld = false
        manualWanted = false
        snap.retryAt = nil
    }

    /// Runs `body` once the backoff has passed, unless something newer was
    /// scheduled or the backoff was reset first.
    private func afterBackoff(_ body: @escaping @Sendable (isolated BandCentral) -> Void) {
        retryID += 1
        let id = retryID
        let wait = max(0, (backoff.until ?? Date()).timeIntervalSinceNow)
        queue.asyncAfter(deadline: .now() + wait) { [weak self] in
            self?.onQueue { me in
                guard id == me.retryID else { return }
                body(me)
            }
        }
    }

    private func endDrain() {
        if snap.connection == .draining { snap.connection = .ready }
        let w = waiters
        waiters = []
        for c in w { c.resume() }
        publish()
        syncLive()
    }

    private func scheduleStallCheck(_ id: Int) {
        queue.asyncAfter(deadline: .now() + Self.stallCheck) { [weak self] in
            self?.onQueue { $0.checkStall(id) }
        }
    }

    private func checkStall(_ id: Int) {
        guard id == drainID, snap.connection == .draining, let driver else { return }
        if driver.isStalled(now: Date()) {
            self.driver?.disconnected()
            failDrain("stalled")
        } else {
            scheduleStallCheck(id)
        }
    }

    private func write(_ d: Data, for owner: WriteOwner = .sync) {
        guard let peripheral, let command else { return }
        writeOwners.append(owner)
        peripheral.writeValue(d, for: command, type: .withResponse)
    }

    // MARK: Live heart rate

    /// Streams live heart rate into `liveHR` while `on`, from now and after
    /// every reconnect; off stops it. Only for a band whose live packets are
    /// known (`Realtime.layoutConfirmed`): for any other, nothing is sent.
    func setLiveHR(_ on: Bool) {
        guard liveWanted != on else { return }
        liveWanted = on
        if !on { liveReassembler = nil }
        syncLive()
    }

    /// Brings the band's streaming in line with what's wanted, one toggle at
    /// a time and only between drains, then runs a drain that was waiting.
    private func syncLive() {
        guard snap.connection == .ready, command != nil, liveSending == nil, let gen = driver?.gen else { return }
        let want = liveUsable && heldDrain != .manual
        if want != liveOn {
            if want { UserDefaults.standard.set(true, forKey: Self.liveMaybeOnKey) }
            liveSending = want
            write(Realtime.toggle(gen, seq: liveSeq, on: want), for: .live(want))
            liveSeq &+= 1
            return
        }
        if !liveOn, let r = heldDrain, r == .manual || !liveUsable {
            heldDrain = nil
            if r == .manual || backoff.allows(Date()) {
                beginDrain(r)
            } else {
                drainAfterBackoff()
            }
        }
    }

    /// Live heart rate is wanted and this band can give it: a band it can't
    /// (a 5.0, or a toggle that failed) holds no drains.
    private var liveUsable: Bool {
        guard liveWanted, !liveFailed, let gen = driver?.gen else { return false }
        return Realtime.layoutConfirmed(gen)
    }

    /// Keeps a drain for when live heart rate stops. A manual drain waits
    /// for its own end; the others return at once, as a held-off drain does.
    private func holdForLive(_ reason: DrainReason) -> Bool {
        if heldDrain != .manual, heldDrain != reason {
            Self.log.info("drain waits for live heart rate: \(reason.rawValue, privacy: .public)")
            heldDrain = reason
        }
        syncLive()
        return reason == .manual
    }

    /// The band answered a toggle. A failed "on" isn't tried again on this
    /// connection; a failed "off" counts as off, so a waiting drain still
    /// runs (live packets in a drain are only kept with it).
    private func liveAnswered(_ on: Bool, error: (any Error)?) {
        liveSending = nil
        if let error {
            Self.log.error("live heart rate \(on ? "on" : "off", privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
            if on { liveFailed = true }
            liveOn = false
        } else {
            liveOn = on
            if !on { UserDefaults.standard.set(false, forKey: Self.liveMaybeOnKey) }
        }
        if snap.liveHR != liveOn {
            snap.liveHR = liveOn
            publish()
        }
        syncLive()
    }

    /// One notification on the data characteristic, while live heart rate
    /// is wanted.
    private func feedLive(_ value: Data, gen: Gen) {
        if liveReassembler?.gen != gen { liveReassembler = Reassembler(gen: gen) }
        for f in liveReassembler!.feed(value) {
            if let hr = Realtime.parse(f) { liveSink.yield(hr) }
        }
    }

    // MARK: Connection

    /// Connects to the paired band, or resumes a connection iOS restored.
    /// The connect never times out: iOS completes it whenever the band comes
    /// into range, and wakes the app to say so.
    private func connectPaired() {
        guard let central, central.state == .poweredOn, let paired = snap.paired else { return }
        let p: CBPeripheral
        if let peripheral, peripheral.identifier == paired.id {
            p = peripheral
        } else if let known = central.retrievePeripherals(withIdentifiers: [paired.id]).first {
            p = known
        } else {
            snap.error = "This phone has lost track of the band. Forget it and pair it again."
            return
        }
        p.delegate = delegate
        peripheral = p
        if p.state == .connected {
            wake = true
            didConnect(p)
        } else {
            central.connect(p)
            snap.connection = .connecting
        }
    }

    /// The link is gone: whatever the band sent since its last ack, it
    /// sends again.
    private func linkLost() {
        driver?.disconnected()
        command = nil
        notifying = []
        wake = false
        writeOwners = []
        liveOn = false
        liveSending = nil
        liveFailed = false
        liveReassembler = nil
        // A drain held for live heart rate goes with the link: its waiters
        // are let go below, and the next connect decides afresh.
        heldDrain = nil
        snap.liveHR = false
        snap.connection = .none
        endDrain()
    }

    private func checkReady() {
        guard snap.connection == .connected, command != nil, notifying.count == Channel.allCases.count else { return }
        snap.connection = .ready
        publish()
        let restored = wake
        wake = false
        // A band may still stream from before (a crash, a dropped link):
        // counting it as on gets it turned off if it isn't wanted. If it is,
        // "on" goes again, since the band may have forgotten.
        liveOn = !liveWanted && UserDefaults.standard.bool(forKey: Self.liveMaybeOnKey)
        defer { syncLive() }
        if manualWanted {
            manualWanted = false
            beginDrain(.manual)
        } else if !backoff.allows(Date()) {
            drainAfterBackoff()
        } else if restored {
            drainIfDue()
        } else {
            beginDrain(.connect)
        }
    }

    private func publish() {
        sink.yield(snap)
    }
}

// MARK: CoreBluetooth callbacks, from CentralDelegate on `queue`

extension BandCentral {
    func didUpdateState(_ c: CBCentralManager) {
        switch c.state {
        case .poweredOn: snap.bluetooth = .on
        case .poweredOff: snap.bluetooth = .off
        case .unauthorized: snap.bluetooth = .unauthorized
        case .unsupported: snap.bluetooth = .unsupported
        default: snap.bluetooth = .unknown
        }
        if c.state == .poweredOn {
            connectPaired()
            if wantScan { scan() }
        } else {
            linkLost()
            snap.scanning = false
        }
        publish()
    }

    func willRestore(_ c: CBCentralManager, peripherals ids: [UUID]) {
        guard let paired = snap.paired, ids.contains(paired.id),
              let p = c.retrievePeripherals(withIdentifiers: [paired.id]).first else { return }
        Self.log.info("restored, band \(p.state == .connected ? "connected" : "pending", privacy: .public)")
        p.delegate = delegate
        peripheral = p
    }

    func didDiscover(_ p: CBPeripheral, services: [String], localName: String?, rssi: Int) {
        guard let gen = services.lazy.compactMap(Gen.init(serviceUUID:)).first else { return }
        let name = p.name ?? localName ?? gen.model
        discovered[p.identifier] = p
        // 127 means the radio had no reading.
        let found = BandSnapshot.Found(id: p.identifier, name: name, gen: gen, rssi: rssi == 127 ? -100 : rssi)
        if let i = snap.found.firstIndex(where: { $0.id == found.id }) {
            snap.found[i] = found
        } else {
            snap.found.append(found)
        }
        publish()
    }

    func didConnect(_ p: CBPeripheral) {
        guard p === peripheral else { return }
        snap.connection = .connected
        command = nil
        notifying = []
        p.discoverServices(Self.services)
        publish()
    }

    /// A failed connect, or a dropped link: connect again, with no timeout.
    func didDisconnect(_ p: CBPeripheral, error: (any Error)?) {
        guard p === peripheral else { return }
        if let error { Self.log.info("disconnected: \(error.localizedDescription, privacy: .public)") }
        linkLost()
        guard snap.paired != nil, let central, central.state == .poweredOn else { publish(); return }
        if holdReconnect, !backoff.allows(Date()) {
            holdReconnect = false
            reconnectHeld = true
            let id = p.identifier
            afterBackoff { me in
                me.reconnectHeld = false
                guard me.peripheral?.identifier == id, me.snap.connection == .none else { return }
                me.connectPaired()
                me.publish()
            }
        } else {
            holdReconnect = false
            central.connect(p)
            snap.connection = .connecting
        }
        publish()
    }

    func didDiscoverServices(_ p: CBPeripheral, error: (any Error)?) {
        guard p === peripheral, var paired = snap.paired else { return }
        let found = (p.services ?? []).lazy.compactMap { s in Gen(serviceUUID: s.uuid.uuidString).map { (s, $0) } }.first
        guard error == nil, let (service, gen) = found else {
            failSetup(p, "Couldn't find the band's data service.")
            return
        }
        if paired.gen != gen {
            paired.gen = gen
            PairedBand.save(paired)
            snap.paired = paired
        }
        if driver?.gen != gen { driver = SyncDriver(gen: gen) }
        let uuids = [gen.commandUUID, gen.responseUUID, gen.eventsUUID, gen.dataUUID].map { CBUUID(string: $0) }
        p.discoverCharacteristics(uuids, for: service)
    }

    func didDiscoverCharacteristics(_ p: CBPeripheral, service: CBService, error: (any Error)?) {
        guard p === peripheral, let gen = driver?.gen else { return }
        for c in service.characteristics ?? [] {
            let uuid = c.uuid.uuidString.lowercased()
            if uuid == gen.commandUUID {
                command = c
            } else if let ch = Channel(gen: gen, characteristicUUID: uuid) {
                if c.isNotifying { notifying.insert(ch) } else { p.setNotifyValue(true, for: c) }
            }
        }
        guard command != nil else {
            failSetup(p, "Couldn't find the band's command channel.")
            return
        }
        checkReady()
    }

    func didUpdateNotificationState(_ p: CBPeripheral, characteristic c: CBCharacteristic, error: (any Error)?) {
        guard p === peripheral, let gen = driver?.gen,
              let ch = Channel(gen: gen, characteristicUUID: c.uuid.uuidString) else { return }
        if let error {
            Self.log.error("subscribe failed: \(error.localizedDescription, privacy: .public)")
            failSetup(p, "Couldn't subscribe to the band.")
            return
        }
        if c.isNotifying { notifying.insert(ch) } else { notifying.remove(ch) }
        checkReady()
    }

    /// One notification. The save inside `receive` finishes before its ack
    /// is written, with no suspension in between.
    func didUpdateValue(_ p: CBPeripheral, characteristic c: CBCharacteristic, error: (any Error)?) {
        guard p === peripheral, error == nil, let value = c.value, let gen = driver?.gen,
              let ch = Channel(gen: gen, characteristicUUID: c.uuid.uuidString) else { return }
        if ch == .data, liveWanted { feedLive(value, gen: gen) }
        guard snap.connection == .draining else {
            if snap.connection == .ready { drainIfDue() }
            return
        }
        let store = store
        let device = p.identifier.uuidString
        let before = driver?.savedFrames ?? 0
        let out = driver?.receive(value, on: ch, now: Date()) { frames in
            try store.save(gen: gen, device: device, frames: frames, now: Date())
        } ?? .none
        apply(out)
        if case .done = out { return }
        if (driver?.savedFrames ?? 0) > before {
            snap.pending = store.counts().pending
            publish()
            kickUpload()
        }
    }

    func didWriteValue(_ p: CBPeripheral, error: (any Error)?) {
        guard p === peripheral else { return }
        if !writeOwners.isEmpty, case let .live(on) = writeOwners.removeFirst() {
            liveAnswered(on, error: error)
            return
        }
        guard driver != nil else { return }
        let draining = driver?.phase == .draining
        if let next = driver?.didWrite(error: error) {
            write(next)
        } else if draining, driver?.phase == .failed {
            failDrain(driver?.failure ?? "write failed")
        }
    }
}
