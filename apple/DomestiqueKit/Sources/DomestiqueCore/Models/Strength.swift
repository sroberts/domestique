import Foundation

// Workouts, sessions and sets: internal/store/templates.go and
// internal/strength. Session, SetRecord, Template and their parts are written
// back with PUT, which replaces the record, so they carry every field Go reads.

// MARK: - Workouts

public struct TargetSet: Codable, Hashable, Sendable {
    public var reps: Int
    public var weightKg: Double

    public init(reps: Int, weightKg: Double) {
        self.reps = reps
        self.weightKg = weightKg
    }

    enum CodingKeys: String, CodingKey {
        case reps
        case weightKg = "weight_kg"
    }
}

public struct Exercise: Codable, Hashable, Sendable {
    public var name: String
    @OrEmpty public var sets: [TargetSet]
    /// Rest after each set; in a circuit, after this exercise (the last one's
    /// is the rest between rounds).
    public var restSeconds: Int
    public var notes: String?
    /// Adjacent exercises sharing a key form a circuit.
    public var circuit: String?
    /// As many rounds as possible: every exercise of the circuit carries it.
    public var amrap: Bool?
    /// An AMRAP circuit's time cap, carried by each of its exercises.
    public var capSeconds: Int?
    /// Why the prescription moved this exercise ("Hold 100 kg: …"); read only.
    public var change: String?

    public init(
        name: String, sets: [TargetSet], restSeconds: Int, notes: String? = nil, circuit: String? = nil,
        amrap: Bool? = nil, capSeconds: Int? = nil, change: String? = nil
    ) {
        self.name = name
        self.sets = sets
        self.restSeconds = restSeconds
        self.notes = notes
        self.circuit = circuit
        self.amrap = amrap
        self.capSeconds = capSeconds
        self.change = change
    }

    enum CodingKeys: String, CodingKey {
        case name, sets, notes, circuit, amrap, change
        case restSeconds = "rest_seconds"
        case capSeconds = "cap_seconds"
    }
}

/// A circuit's rounds and rest between rounds. Filled on read; on write it
/// expands each exercise's one set into the rounds.
public struct CircuitSpec: Codable, Hashable, Sendable {
    public var key: String
    /// Left out for an AMRAP circuit.
    public var rounds: Int?
    public var amrap: Bool?
    public var roundRestSeconds: Int?
    /// An AMRAP circuit's time cap; 0 takes it off.
    public var capSeconds: Int?

    public init(key: String, rounds: Int? = nil, amrap: Bool? = nil, roundRestSeconds: Int? = nil, capSeconds: Int? = nil) {
        self.key = key
        self.rounds = rounds
        self.amrap = amrap
        self.roundRestSeconds = roundRestSeconds
        self.capSeconds = capSeconds
    }

    enum CodingKeys: String, CodingKey {
        case key, rounds, amrap
        case roundRestSeconds = "round_rest_seconds"
        case capSeconds = "cap_seconds"
    }
}

public struct Template: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    @OrEmpty public var exercises: [Exercise]
    public var circuits: [CircuitSpec]?
    public var updatedAt: Int64

    public init(id: String, name: String, exercises: [Exercise], circuits: [CircuitSpec]? = nil, updatedAt: Int64) {
        self.id = id
        self.name = name
        self.exercises = exercises
        self.circuits = circuits
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case id, name, exercises, circuits
        case updatedAt = "updated_at"
    }
}

/// GET /v1/templates: each workout and when it was last done.
@dynamicMemberLookup
public struct TemplateRow: Codable, Hashable, Sendable, Identifiable {
    public var template: Template
    public var lastDoneAt: Int64?

    public var id: String { template.id }

    public subscript<T>(dynamicMember path: KeyPath<Template, T>) -> T { template[keyPath: path] }

    public init(template: Template, lastDoneAt: Int64?) {
        self.template = template
        self.lastDoneAt = lastDoneAt
    }

    enum CodingKeys: String, CodingKey {
        case lastDoneAt = "last_done_at"
    }

    public init(from decoder: any Decoder) throws {
        template = try Template(from: decoder)
        lastDoneAt = try decoder.container(keyedBy: CodingKeys.self).decodeIfPresent(Int64.self, forKey: .lastDoneAt)
    }

    public func encode(to encoder: any Encoder) throws {
        try template.encode(to: encoder)
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeNullable(lastDoneAt, forKey: .lastDoneAt)
    }
}

/// GET /v1/exercises: a name seen before, with a starting point for its sets.
public struct ExerciseSuggestion: Codable, Hashable, Sendable {
    public var name: String
    @OrEmpty public var sets: [TargetSet]
    public var restSeconds: Int
    /// 0: only in templates, never lifted.
    public var lastAt: Int64

    enum CodingKeys: String, CodingKey {
        case name, sets
        case restSeconds = "rest_seconds"
        case lastAt = "last_at"
    }
}

/// GET and PUT /v1/plans/{date}: the workout planned for a day.
public struct PlanDay: Codable, Hashable, Sendable {
    public var date: String
    public var templateID: String?
    public var id: String?

    enum CodingKeys: String, CodingKey {
        case date, id
        case templateID = "template_id"
    }
}

/// PUT /v1/plans/{date}.
public struct PlanRequest: Codable, Hashable, Sendable {
    public var templateID: String

    public init(templateID: String) {
        self.templateID = templateID
    }

    enum CodingKeys: String, CodingKey {
        case templateID = "template_id"
    }
}

/// GET /v1/templates/{id}/prescribed: the workout adjusted for the day.
public struct Prescribed: Codable, Hashable, Sendable {
    public var date: String
    public var plan: Template
    public var template: Template
    public var readiness: Readiness
}

/// POST /v1/templates/parse: a draft workout read from text, not saved.
public struct ParsedTemplate: Codable, Hashable, Sendable {
    public var name: String
    @OrEmpty public var exercises: [Exercise]
}

/// A finished workout read from text (POST /v1/sessions/parse-log), which is
/// also the body of POST /v1/sessions/logged once the athlete has checked it.
public struct LoggedDraft: Codable, Hashable, Sendable {
    public var name: String
    public var startedAt: Int64
    public var minutes: Int
    @OrEmpty public var exercises: [Exercise]
    /// What the text mentioned that isn't lifting; never saved.
    public var notLogged: [String]?

    public init(name: String, startedAt: Int64, minutes: Int, exercises: [Exercise], notLogged: [String]? = nil) {
        self.name = name
        self.startedAt = startedAt
        self.minutes = minutes
        self.exercises = exercises
        self.notLogged = notLogged
    }

    enum CodingKeys: String, CodingKey {
        case name, minutes, exercises
        case startedAt = "started_at"
        case notLogged = "not_logged"
    }
}

/// `{"text": …}`: the body of the parse endpoints.
public struct TextRequest: Codable, Hashable, Sendable {
    public var text: String

    public init(text: String) {
        self.text = text
    }
}

/// `{"id": …}`: what creating something answers.
public struct IDResult: Codable, Hashable, Sendable {
    public var id: String
}

// MARK: - Sessions

/// How much of a plan was lifted. Named apart from Foundation's `Progress`.
public struct SessionProgress: Codable, Hashable, Sendable {
    /// Every set logged.
    public var done: Int
    /// Of those, timed under 5 s (or 2 s a rep): noted, still counted.
    public var short: Int
    public var planned: Int

    public init(done: Int, short: Int, planned: Int) {
        self.done = done
        self.short = short
        self.planned = planned
    }
}

public struct Session: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var templateID: String
    public var name: String
    public var plan: [Exercise]
    public var startedAt: Int64
    public var finishedAt: Int64?
    /// Whoop's; the server ignores it on upload.
    public var strain: Double?
    public var updatedAt: Int64
    /// Server clock minus the device's, sent with each upload.
    public var clockOffsetMs: Int64
    /// Manual heart rate alignment; nil is automatic. Set through /hr-shift.
    public var hrShiftMs: Int64?
    /// How much of the plan was lifted: server lists only.
    public var progress: SessionProgress?

    public init(
        id: String, templateID: String, name: String, plan: [Exercise], startedAt: Int64, finishedAt: Int64? = nil,
        strain: Double? = nil, updatedAt: Int64, clockOffsetMs: Int64 = 0, hrShiftMs: Int64? = nil, progress: SessionProgress? = nil
    ) {
        self.id = id
        self.templateID = templateID
        self.name = name
        self.plan = plan
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.strain = strain
        self.updatedAt = updatedAt
        self.clockOffsetMs = clockOffsetMs
        self.hrShiftMs = hrShiftMs
        self.progress = progress
    }

    enum CodingKeys: String, CodingKey {
        case id, name, plan, strain, progress
        case templateID = "template_id"
        case startedAt = "started_at"
        case finishedAt = "finished_at"
        case updatedAt = "updated_at"
        case clockOffsetMs = "clock_offset_ms"
        case hrShiftMs = "hr_shift_ms"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        templateID = try c.decodeIfPresent(String.self, forKey: .templateID) ?? ""
        name = try c.decode(String.self, forKey: .name)
        plan = try c.decodeIfPresent([Exercise].self, forKey: .plan) ?? []
        startedAt = try c.decode(Int64.self, forKey: .startedAt)
        finishedAt = try c.decodeIfPresent(Int64.self, forKey: .finishedAt)
        strain = try c.decodeIfPresent(Double.self, forKey: .strain)
        updatedAt = try c.decode(Int64.self, forKey: .updatedAt)
        clockOffsetMs = try c.decodeIfPresent(Int64.self, forKey: .clockOffsetMs) ?? 0
        hrShiftMs = try c.decodeIfPresent(Int64.self, forKey: .hrShiftMs)
        progress = try c.decodeIfPresent(SessionProgress.self, forKey: .progress)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(templateID, forKey: .templateID)
        try c.encode(name, forKey: .name)
        try c.encode(plan, forKey: .plan)
        try c.encode(startedAt, forKey: .startedAt)
        try c.encodeNullable(finishedAt, forKey: .finishedAt)
        try c.encodeNullable(strain, forKey: .strain)
        try c.encode(updatedAt, forKey: .updatedAt)
        try c.encode(clockOffsetMs, forKey: .clockOffsetMs)
        try c.encodeNullable(hrShiftMs, forKey: .hrShiftMs)
        try c.encodeIfPresent(progress, forKey: .progress)
    }
}

/// PUT /v1/sessions/{id}: the session's id, or the one it was merged into.
public struct SessionPutResult: Codable, Hashable, Sendable {
    public var id: String
    public var mergedInto: String?

    enum CodingKeys: String, CodingKey {
        case id
        case mergedInto = "merged_into"
    }
}

public struct SetRecord: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var sessionID: String
    public var exerciseIndex: Int
    public var exerciseName: String
    public var setIndex: Int
    public var targetReps: Int
    public var targetWeightKg: Double
    public var reps: Int
    public var weightKg: Double
    public var startedAt: Int64
    public var endedAt: Int64
    public var updatedAt: Int64

    public init(
        id: String, sessionID: String, exerciseIndex: Int, exerciseName: String, setIndex: Int, targetReps: Int,
        targetWeightKg: Double, reps: Int, weightKg: Double, startedAt: Int64, endedAt: Int64, updatedAt: Int64
    ) {
        self.id = id
        self.sessionID = sessionID
        self.exerciseIndex = exerciseIndex
        self.exerciseName = exerciseName
        self.setIndex = setIndex
        self.targetReps = targetReps
        self.targetWeightKg = targetWeightKg
        self.reps = reps
        self.weightKg = weightKg
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case id, reps
        case sessionID = "session_id"
        case exerciseIndex = "exercise_index"
        case exerciseName = "exercise_name"
        case setIndex = "set_index"
        case targetReps = "target_reps"
        case targetWeightKg = "target_weight_kg"
        case weightKg = "weight_kg"
        case startedAt = "started_at"
        case endedAt = "ended_at"
        case updatedAt = "updated_at"
    }
}

/// Where the athlete is in a live session's phases.
public enum Phase: String, Codable, Hashable, Sendable {
    case ready, active, rest, last
}

/// Where the athlete is in a session. Lives on the device only: it is
/// stripped before a session is uploaded.
public struct Cursor: Codable, Hashable, Sendable {
    /// Index into the flattened list of planned sets.
    public var index: Int
    public var phase: Phase
    /// Epoch ms when the current phase began.
    public var phaseStartedAt: Int64
    /// Rest target for the current rest, in seconds.
    public var restS: Int
    /// Weight carried forward per exercise index after an adjustment. String
    /// keys, as JSON has them.
    public var weightOverride: [String: Double]
    /// Indices of planned sets that were skipped.
    public var skipped: [Int]
    /// The set just logged, editable during rest.
    public var lastSetID: String?
    /// Plan index of each circuit ended early, which isn't offered another round.
    public var ended: [Int]?

    public init(
        index: Int = 0, phase: Phase = .ready, phaseStartedAt: Int64, restS: Int = 0, weightOverride: [String: Double] = [:],
        skipped: [Int] = [], lastSetID: String? = nil, ended: [Int]? = nil
    ) {
        self.index = index
        self.phase = phase
        self.phaseStartedAt = phaseStartedAt
        self.restS = restS
        self.weightOverride = weightOverride
        self.skipped = skipped
        self.lastSetID = lastSetID
        self.ended = ended
    }

    enum CodingKeys: String, CodingKey {
        case index, phase, skipped, ended
        case phaseStartedAt = "phase_started_at"
        case restS = "rest_s"
        case weightOverride = "weight_override"
        case lastSetID = "last_set_id"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        index = try c.decode(Int.self, forKey: .index)
        phase = try c.decode(Phase.self, forKey: .phase)
        phaseStartedAt = try c.decode(Int64.self, forKey: .phaseStartedAt)
        restS = try c.decode(Int.self, forKey: .restS)
        weightOverride = try c.decodeIfPresent([String: Double].self, forKey: .weightOverride) ?? [:]
        skipped = try c.decodeIfPresent([Int].self, forKey: .skipped) ?? []
        lastSetID = try c.decodeIfPresent(String.self, forKey: .lastSetID)
        ended = try c.decodeIfPresent([Int].self, forKey: .ended)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(index, forKey: .index)
        try c.encode(phase, forKey: .phase)
        try c.encode(phaseStartedAt, forKey: .phaseStartedAt)
        try c.encode(restS, forKey: .restS)
        try c.encode(weightOverride, forKey: .weightOverride)
        try c.encode(skipped, forKey: .skipped)
        try c.encodeNullable(lastSetID, forKey: .lastSetID)
        try c.encodeIfPresent(ended, forKey: .ended)
    }
}

/// A session as the device keeps it: the record plus its cursor, in one
/// object, the way the PWA's IndexedDB holds it.
@dynamicMemberLookup
public struct LocalSession: Codable, Hashable, Sendable, Identifiable {
    public var session: Session
    public var cursor: Cursor

    public var id: String { session.id }

    public subscript<T>(dynamicMember path: WritableKeyPath<Session, T>) -> T {
        get { session[keyPath: path] }
        set { session[keyPath: path] = newValue }
    }

    public init(session: Session, cursor: Cursor) {
        self.session = session
        self.cursor = cursor
    }

    enum CodingKeys: String, CodingKey {
        case cursor
    }

    public init(from decoder: any Decoder) throws {
        session = try Session(from: decoder)
        cursor = try decoder.container(keyedBy: CodingKeys.self).decode(Cursor.self, forKey: .cursor)
    }

    public func encode(to encoder: any Encoder) throws {
        try session.encode(to: encoder)
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(cursor, forKey: .cursor)
    }
}

/// PUT /v1/sessions/{id}/hr-shift: ms heart rate moves earlier, or nil to go
/// back to automatic.
public struct HRShiftRequest: Codable, Hashable, Sendable {
    public var shiftMs: Int64?

    public init(shiftMs: Int64?) {
        self.shiftMs = shiftMs
    }

    enum CodingKeys: String, CodingKey {
        case shiftMs = "shift_ms"
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeNullable(shiftMs, forKey: .shiftMs)
    }
}

// MARK: - Summary

public struct HRSample: Codable, Hashable, Sendable {
    /// Epoch ms.
    public var t: Int64
    public var bpm: Int

    public init(t: Int64, bpm: Int) {
        self.t = t
        self.bpm = bpm
    }
}

public struct SetStat: Codable, Hashable, Sendable {
    public var setID: String
    public var hasHR: Bool
    public var peakBPM: Int
    public var avgBPM: Int
    public var zone: Int
    public var recoveryDrop: Int
    public var recoveryWindowS: Int
    /// Rest actually taken before the next set; 0 for the last.
    public var restS: Int

    enum CodingKeys: String, CodingKey {
        case zone
        case setID = "set_id"
        case hasHR = "has_hr"
        case peakBPM = "peak_bpm"
        case avgBPM = "avg_bpm"
        case recoveryDrop = "recovery_drop"
        case recoveryWindowS = "recovery_window_s"
        case restS = "rest_s"
    }
}

public enum AlignmentSource: OpenEnum {
    case auto, manual, none, unknown(String)
    public static let cases: [(AlignmentSource, String)] = [(.auto, "auto"), (.manual, "manual"), (.none, "none")]
}

public struct Alignment: Codable, Hashable, Sendable {
    public var clockOffsetMs: Int64
    /// How far heart rate was moved earlier to meet the sets, in ms.
    public var hrShiftMs: Int64
    public var source: AlignmentSource
    public var confidence: Double

    enum CodingKeys: String, CodingKey {
        case source, confidence
        case clockOffsetMs = "clock_offset_ms"
        case hrShiftMs = "hr_shift_ms"
    }
}

public enum HRStatus: OpenEnum {
    case ready, pending, none, unknown(String)
    public static let cases: [(HRStatus, String)] = [(.ready, "ready"), (.pending, "pending"), (.none, "none")]
}

public enum EffortLevel: OpenEnum {
    case easy, working, hard, limit, unknown(String)
    public static let cases: [(EffortLevel, String)] = [(.easy, "easy"), (.working, "working"), (.hard, "hard"), (.limit, "limit")]
}

/// System 1's reading of how hard one set was.
public struct Effort: Codable, Hashable, Sendable {
    public var level: EffortLevel
    /// 0 to 3.
    public var score: Double
}

/// Prose from Outpost's LLM, or the promise of it.
public struct AINote: Codable, Hashable, Sendable {
    public var text: String?
    public var pending: Bool?

    public init(text: String? = nil, pending: Bool? = nil) {
        self.text = text
        self.pending = pending
    }
}

public struct SessionRef: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var startedAt: Int64
    public var finishedAt: Int64
    public var sets: Int

    enum CodingKeys: String, CodingKey {
        case id, name, sets
        case startedAt = "started_at"
        case finishedAt = "finished_at"
    }
}

/// GET /v1/sessions/{id}/summary.
public struct Summary: Codable, Hashable, Sendable {
    public var session: Session
    @OrEmpty public var sets: [SetRecord]
    @OrEmpty public var hr: [HRSample]
    public var hrStatus: HRStatus
    public var maxHR: Int
    /// The five zone floors, bpm.
    @OrEmpty public var zones: [Int]
    public var durationS: Int
    public var volumeKg: Double
    public var totalReps: Int
    public var peakBPM: Int
    public var avgBPM: Int
    /// Seconds in each zone; index 0 is below zone 1.
    @OrEmpty public var zoneSeconds: [Int]
    @OrEmpty public var setStats: [SetStat]
    public var progress: SessionProgress
    public var alignment: Alignment?
    /// By set id.
    public var efforts: [String: Effort]?
    public var effortsPending: Bool?
    public var note: AINote?
    /// Other finished sessions the same day, which this one can merge with.
    public var sameDay: [SessionRef]?
    /// One of sameDay that looks like this session's first part.
    public var suggestMerge: String?

    enum CodingKeys: String, CodingKey {
        case session, sets, hr, zones, progress, alignment, efforts, note
        case hrStatus = "hr_status"
        case maxHR = "max_hr"
        case durationS = "duration_s"
        case volumeKg = "volume_kg"
        case totalReps = "total_reps"
        case peakBPM = "peak_bpm"
        case avgBPM = "avg_bpm"
        case zoneSeconds = "zone_seconds"
        case setStats = "set_stats"
        case effortsPending = "efforts_pending"
        case sameDay = "same_day"
        case suggestMerge = "suggest_merge"
    }
}

// MARK: - Merging

/// POST /v1/sessions/{id}/merge?dry_run=1: what a merge would make.
public struct MergePreview: Codable, Hashable, Sendable {
    /// The session kept (the earlier one).
    public var id: String
    /// The one merged into it.
    public var merged: String
    public var name: String
    @OrEmpty public var plan: [Exercise]
    public var sets: Int
    public var startedAt: Int64
    public var finishedAt: Int64?

    enum CodingKeys: String, CodingKey {
        case id, merged, name, plan, sets
        case startedAt = "started_at"
        case finishedAt = "finished_at"
    }
}

/// POST /v1/sessions/{id}/merge: the session kept and the one merged away.
public struct MergeResult: Codable, Hashable, Sendable {
    public var id: String
    public var merged: String
}

/// `{"with": …}`: the body of a merge.
public struct MergeRequest: Codable, Hashable, Sendable {
    public var with: String

    public init(with: String) {
        self.with = with
    }
}

/// GET /v1/sessions/merged: one session merged into another.
public struct Merge: Codable, Hashable, Sendable {
    public var from: String
    public var into: String
    public var mergedAt: Int64

    enum CodingKeys: String, CodingKey {
        case from, into
        case mergedAt = "merged_at"
    }
}

// MARK: - Exercise names

/// An exercise name counted as another, from System 1.
public struct ExerciseAlias: Codable, Hashable, Sendable {
    public var name: String
    public var to: String
    public var p: Double?
    public var at: Int64
    public var undone: Bool?
}

public enum MuscleGroup: OpenEnum {
    case legs, posterior, push, pull, core, unknown(String)
    public static let cases: [(MuscleGroup, String)] = [
        (.legs, "legs"), (.posterior, "posterior"), (.push, "push"), (.pull, "pull"), (.core, "core"),
    ]
}

public struct GroupLabel: Codable, Hashable, Sendable {
    public var key: MuscleGroup
    public var label: String
}

/// One lift and its muscle group (nil for none).
public struct ExerciseGroup: Codable, Hashable, Sendable {
    public var name: String
    public var group: MuscleGroup?
    /// The athlete picked it, rather than the name's guess.
    public var chosen: Bool

    enum CodingKeys: String, CodingKey {
        case name, group, chosen
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        let g = try c.decodeIfPresent(String.self, forKey: .group) ?? ""
        group = g.isEmpty ? nil : MuscleGroup(rawValue: g)
        chosen = try c.decodeIfPresent(Bool.self, forKey: .chosen) ?? false
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(name, forKey: .name)
        try c.encode(group?.rawValue ?? "", forKey: .group)
        try c.encode(chosen, forKey: .chosen)
    }
}

/// GET /v1/exercise-groups.
public struct ExerciseGroups: Codable, Hashable, Sendable {
    @OrEmpty public var groups: [GroupLabel]
    @OrEmpty public var exercises: [ExerciseGroup]
}

/// PUT /v1/exercise-groups/{name}: "" for none.
public struct GroupRequest: Codable, Hashable, Sendable {
    public var group: String

    public init(group: MuscleGroup?) {
        self.group = group?.rawValue ?? ""
    }
}
