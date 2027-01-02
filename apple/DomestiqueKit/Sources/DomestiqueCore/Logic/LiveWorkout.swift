import Foundation

// The stateful half of workout.svelte.ts, as a value: where the athlete is,
// and what one tap does next. Each step changes a copy and says what has to
// be written; the app writes it to the LocalStore and only then shows the
// copy, so a crash or a dead battery resumes exactly where it stopped.

/// What a step of the live session has to write before the screen moves on.
public struct SessionWrites: Hashable, Sendable {
    /// How much of the session record a step changed.
    public enum Record: Int, Comparable, Sendable {
        /// Nothing.
        case none
        /// The cursor only: saved, never queued (`LocalStore.saveCursor`).
        case cursor
        /// The plan or the record itself: saved and queued (`saveSession`).
        case session

        public static func < (a: Record, b: Record) -> Bool { a.rawValue < b.rawValue }
    }

    /// Sets to save, in order, before the record.
    public var sets: [SetRecord] = []
    public var record: Record = .none
    /// The session is thrown away (`LocalStore.discardSession`).
    public var discard = false

    public init() {}

    /// Nothing to write: the step didn't apply.
    public var isEmpty: Bool { sets.isEmpty && record == .none && !discard }

    /// Sets, session records and deletes go through the outbox, so the sync
    /// queue is kicked; a cursor alone never syncs.
    public var kicks: Bool { !sets.isEmpty || record == .session || discard }

    mutating func cursor() { record = max(record, .cursor) }
    mutating func session() { record = .session }

    mutating func set(_ s: SetRecord) {
        if let i = sets.firstIndex(where: { $0.id == s.id }) { sets[i] = s } else { sets.append(s) }
    }
}

/// A live session and its logged sets, with every step the session screen
/// can take. Mirrors the PWA's `Workout` class.
public struct LiveWorkout: Hashable, Sendable {
    public private(set) var session: LocalSession {
        didSet {
            if oldValue.session.plan != session.session.plan { slots = Rounds.slotsOf(session.session.plan) }
        }
    }
    public private(set) var sets: [SetRecord]
    /// The planned sets in the order they're done.
    public private(set) var slots: [Slot]
    /// The plan and place before a circuit was ended, until the next set
    /// starts: ending is one tap, so it can be taken back.
    public private(set) var unended: Replanned?
    /// Plan index of the circuit `unended` would bring back, when it was
    /// ended by its cap: brought back, it runs on past the cap, uncapped.
    private var unendedCap: Int?
    /// The capped AMRAP just ended at its cap, for the screen to say so; the
    /// screen clears it.
    public var capEnded: Circuit?

    public init(session: LocalSession, sets: [SetRecord]) {
        self.session = session
        self.sets = sets
        slots = Rounds.slotsOf(session.session.plan)
    }

    public var cursor: Cursor { session.cursor }
    public var plan: [Exercise] { session.session.plan }

    /// The set at the cursor, or nil once every set is done or skipped.
    public var current: Slot? { Rounds.slot(slots, cursor.index) }

    /// The set just logged, editable during rest.
    public var lastSet: SetRecord? {
        guard let id = cursor.lastSetID else { return nil }
        return sets.first { $0.id == id }
    }

    /// Planned sets that are neither done nor skipped.
    public var remaining: Int { slots.count - cursor.index }

    /// The next planned set after index that wasn't skipped.
    public func nextAfter(_ index: Int) -> Slot? { WorkoutPlan.nextAfter(slots, cursor, index) }

    /// Target for a slot, with any carried-forward weight applied.
    public func target(_ slot: Slot) -> TargetSet { Weights.targetWith(slot, cursor.weightOverride) }

    /// Sets done in an exercise, for the set ladder.
    public func doneIn(_ exerciseIndex: Int) -> [SetRecord] { sets.filter { $0.exerciseIndex == exerciseIndex } }

    /// Whether the logged weight of this set is carrying to its exercise's next sets.
    public func carries(_ s: SetRecord) -> Bool { WorkoutPlan.carries(s, cursor) }

    // MARK: - Steps

    public mutating func startSet(now: Int64) -> SessionWrites {
        var w = SessionWrites()
        guard current != nil, cursor.phase != .active, cursor.phase != .last else { return w }
        unended = nil
        session.cursor.phase = .active
        session.cursor.phaseStartedAt = now
        w.cursor()
        return w
    }

    /// Finish the active set: it's logged at target and can be adjusted during rest.
    public mutating func finishSet(now: Int64, id: String = WorkoutPlan.newId()) -> SessionWrites {
        var w = SessionWrites()
        guard let slot = current, cursor.phase == .active else { return w }
        let logged = Weights.loggedAt(slot, cursor.weightOverride)
        let rec = SetRecord(
            id: id, sessionID: session.id, exerciseIndex: slot.exerciseIndex, exerciseName: slot.exercise.name,
            setIndex: slot.setIndex, targetReps: logged.targetReps, targetWeightKg: logged.targetWeightKg,
            reps: logged.reps, weightKg: logged.weightKg, startedAt: cursor.phaseStartedAt, endedAt: now, updatedAt: now)
        w.set(rec)
        sets.append(rec)
        var c = cursor
        c.lastSetID = rec.id
        c.index += 1
        WorkoutPlan.skipForward(&c, slots)
        c.phaseStartedAt = now
        if let next = Rounds.slot(slots, c.index) {
            let rest = WorkoutPlan.restAfter(slot, next: next, plan: plan)
            c.restS = rest
            // No rest means straight on to the next exercise of the round.
            c.phase = rest > 0 ? .rest : .ready
        } else {
            c.phase = .last
        }
        session.cursor = c
        saveOrContinue(now, &w)
        return w
    }

    /// What `adjustLast` corrects.
    public enum Field: Sendable {
        case reps, weight
    }

    /// Correct the set just logged. Weight changes carry forward to the rest
    /// of that exercise, unless its next set's weight was chosen separately.
    public mutating func adjustLast(_ field: Field, by delta: Double, now: Int64) -> SessionWrites {
        var w = SessionWrites()
        guard var last = lastSet else { return w }
        switch field {
        case .reps:
            let next = max(0, min(100, last.reps + Int(delta)))
            guard next != last.reps else { return w }
            last.reps = next
        case .weight:
            let next = Weights.clampKg(last.weightKg + delta)
            guard next != last.weightKg else { return w }
            let key = String(last.exerciseIndex)
            if Weights.correctionCarries(cursor.weightOverride[key], last.weightKg) { session.cursor.weightOverride[key] = next }
            last.weightKg = next
        }
        last.updatedAt = now
        replace(last)
        w.set(last)
        w.cursor()
        return w
    }

    /// Change the next set's weight before starting it. It carries to the
    /// rest of that exercise; the set just logged keeps the weight it has.
    public mutating func adjustNext(_ dir: Int) -> SessionWrites {
        var w = SessionWrites()
        guard let slot = current, let kg = Weights.stepNext(cursor, slot, dir) else { return w }
        session.cursor.weightOverride[String(slot.exerciseIndex)] = kg
        w.cursor()
        return w
    }

    /// Edit any logged set after the fact.
    public mutating func editSet(_ id: String, reps: Int, weightKg: Double, now: Int64) -> SessionWrites {
        var w = SessionWrites()
        guard var s = sets.first(where: { $0.id == id }) else { return w }
        s.reps = max(0, min(100, reps))
        s.weightKg = max(0, min(1000, weightKg))
        s.updatedAt = now
        replace(s)
        w.set(s)
        return w
    }

    /// More or less rest, never under 15 s: only while resting.
    public mutating func addRest(_ seconds: Int) -> SessionWrites {
        var w = SessionWrites()
        guard cursor.phase == .rest else { return w }
        session.cursor.restS = max(15, cursor.restS + seconds)
        w.cursor()
        return w
    }

    /// Skip what's left of the current exercise. In a circuit the rounds
    /// carry on without it. With nothing logged and nothing left, the
    /// session finishes.
    public mutating func skipExercise(now: Int64) -> SessionWrites {
        var w = SessionWrites()
        guard let slot = current, cursor.phase != .active else { return w }
        unended = nil // a later change to the plan: no going back past it
        var c = cursor
        for s in slots[c.index...] where s.exerciseIndex == slot.exerciseIndex && !c.skipped.contains(s.index) {
            c.skipped.append(s.index)
        }
        WorkoutPlan.skipForward(&c, slots)
        if c.index >= slots.count {
            guard !sets.isEmpty else {
                session.cursor = c
                return finish(now: now)
            }
            c.phase = .last
        } else {
            c.phase = .ready
        }
        c.phaseStartedAt = now
        session.cursor = c
        // An AMRAP circuit goes on with the exercises left, wherever the one
        // skipped sat in the round; ending the circuit is how it stops.
        saveOrContinue(now, &w)
        return w
    }

    /// Save the cursor; at the end of an AMRAP circuit's round, line up the
    /// next round in the same save, so the screen never shows the circuit
    /// as over.
    private mutating func saveOrContinue(_ now: Int64, _ w: inout SessionWrites) {
        if endAtCap(now, &w) { return }
        if let r = Rounds.withAmrapRound(session, sets, now) { replan(r, now, &w) } else { w.cursor() }
    }

    /// The capped AMRAP running, if any: its clock.
    public var capClock: CapClock? { Rounds.capClock(session, sets, slots: slots) }

    /// Whether a capped AMRAP's time is up and it's waiting to end.
    public func capDue(_ now: Int64) -> Bool { Rounds.capDue(session, sets, now, slots: slots) }

    /// End a capped AMRAP whose time is up. Like ending it by hand, it can
    /// be undone until the next set starts.
    public mutating func endAtCap(now: Int64) -> SessionWrites {
        var w = SessionWrites()
        _ = endAtCap(now, &w)
        return w
    }

    private mutating func endAtCap(_ now: Int64, _ w: inout SessionWrites) -> Bool {
        let before = session
        guard let k = Rounds.capClock(before, sets), let r = Rounds.withCapReached(before, sets, now) else { return false }
        replan(r, now, &w)
        unended = Replanned(plan: before.session.plan, cursor: before.cursor)
        unendedCap = k.circuit.start
        capEnded = k.circuit
        return true
    }

    /// The circuit whose last planned round was just done: it can take
    /// another round.
    public var roundsDone: Circuit? { Rounds.anotherRound(session, sets, slots: slots) }

    /// The circuit under way, once a round has started: it can end.
    public var endable: EndableCircuit? { Rounds.endableCircuit(session, sets, slots: slots) }

    /// One more round of the circuit just finished.
    public mutating func addRound(now: Int64) -> SessionWrites {
        var w = SessionWrites()
        replan(Rounds.withAnotherRound(session, sets, now), now, &w)
        return w
    }

    /// End the circuit under way, keeping the rounds started.
    public mutating func endCircuit(now: Int64) -> SessionWrites {
        var w = SessionWrites()
        let before = session
        guard var r = Rounds.withCircuitEnded(before, sets, now),
              let ended = Rounds.endableCircuit(before, sets)?.circuit.start
        else { return w }
        // Ended by hand before its cap, a capped AMRAP's score is the time it
        // took, not the cap: only the circuit ended loses it.
        r.plan = Rounds.withCapsSettled(r.plan, sets, now) { $0.start != ended }
        replan(r, now, &w)
        unended = Replanned(plan: before.session.plan, cursor: before.cursor)
        unendedCap = nil
        return w
    }

    /// Take back the circuit just ended: the plan and place come back as
    /// they were, a rest running carries on.
    public mutating func undoEndCircuit(now: Int64) -> SessionWrites {
        var w = SessionWrites()
        guard let r = unended else { return w }
        unended = nil
        // Weights chosen and rest added since the end still stand.
        let was = cursor
        var c = r.cursor
        c.weightOverride = was.weightOverride
        c.restS = r.cursor.phase == was.phase ? was.restS : r.cursor.restS
        // Ended by its cap, it now runs past it, until it's ended by hand:
        // this session's plan drops the cap, so the score is the time it
        // really took. A round that had just finished gets its next one
        // lined up.
        let capped = unendedCap
        unendedCap = nil
        var plan = r.plan
        if let capped, let circ = Rounds.circuitsOf(plan).first(where: { $0.start == capped }) {
            for e in circ.start..<circ.end { plan[e].capSeconds = nil }
        }
        replan(Replanned(plan: plan, cursor: c), now, &w)
        if capped != nil { saveOrContinue(now, &w) }
        return w
    }

    /// A changed plan: it syncs, so the server's copy has the rounds
    /// actually done.
    private mutating func replan(_ r: Replanned?, _ now: Int64, _ w: inout SessionWrites) {
        guard let r else { return }
        session.session.plan = r.plan
        session.cursor = r.cursor
        session.session.updatedAt = now
        w.session()
    }

    /// Throw the session away entirely: it was started by mistake.
    public func discard() -> SessionWrites {
        var w = SessionWrites()
        w.discard = true
        return w
    }

    /// End the session. An unfinished active set is discarded, not logged.
    public mutating func finish(now: Int64) -> SessionWrites {
        var w = SessionWrites()
        // A capped AMRAP stopped short by finishing keeps no cap: its score
        // is the time it took.
        session.session.plan = Rounds.withCapsSettled(Rounds.amrapTrimmed(plan, sets), sets, now)
        session.session.finishedAt = now
        session.session.updatedAt = now
        w.session()
        return w
    }

    private mutating func replace(_ s: SetRecord) {
        if let i = sets.firstIndex(where: { $0.id == s.id }) { sets[i] = s }
    }
}
