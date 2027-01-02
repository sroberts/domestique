import Foundation

// A workout as it's being edited: the pure half of WorkoutEdit.svelte.
// Fields hold what was typed and become numbers on save; circuits are runs
// of adjacent exercises sharing an internal token, lettered A, B, C on save.
// Every edit that the PWA announces returns its sentence, for VoiceOver.

/// One target set as typed.
public struct DraftSet: Hashable, Sendable, Identifiable {
    public let id: Int
    public var reps: String
    /// "" is bodyweight.
    public var weight: String

    public init(id: Int, reps: String, weight: String) {
        self.id = id
        self.reps = reps
        self.weight = weight
    }
}

/// One exercise as typed.
public struct DraftExercise: Hashable, Sendable, Identifiable {
    public let id: Int
    public var name: String
    public var rest: Int
    public var notes: String
    public var sets: [DraftSet]
    /// Untouched since it was added: picking a known name may fill it in.
    public var fresh: Bool
    /// Shared with adjacent exercises in a circuit; "" is straight sets.
    public var circuit: String
    /// As many rounds as possible: shared by the circuit, each exercise then
    /// with one set, the target for every round.
    public var amrap: Bool
    /// An AMRAP's time cap in seconds, shared by its circuit; 0 for none.
    public var cap: Int

    public init(id: Int, name: String, rest: Int, notes: String, sets: [DraftSet], fresh: Bool, circuit: String, amrap: Bool, cap: Int) {
        self.id = id
        self.name = name
        self.rest = rest
        self.notes = notes
        self.sets = sets
        self.fresh = fresh
        self.circuit = circuit
        self.amrap = amrap
        self.cap = cap
    }
}

/// A run of adjacent exercises sharing a circuit token: exercises[start..<end].
public struct DraftCircuit: Hashable, Sendable {
    public var token: String
    public var letter: String
    public var start: Int
    public var end: Int

    public var count: Int { end - start }
    public func contains(_ i: Int) -> Bool { i >= start && i < end }
}

/// A field that can be wrong, for the error summary and focus.
public enum DraftField: Hashable, Sendable {
    case name
    case exercises
    case exerciseName(Int)
    case reps(exercise: Int, set: Int)
    case weight(exercise: Int, set: Int)

    /// The exercise the field belongs to, if any.
    public var exercise: Int? {
        switch self {
        case .name, .exercises: nil
        case .exerciseName(let e), .reps(let e, _), .weight(let e, _): e
        }
    }
}

/// What a removed exercise needs to come back exactly as it was.
public struct RemovedExercise: Hashable, Sendable {
    public var exercise: DraftExercise
    public var index: Int
    public var label: String
    /// Every exercise's circuit, rest, amrap and cap before the removal.
    fileprivate var before: [Int: Links]
}

fileprivate struct Links: Hashable, Sendable {
    var circuit: String
    var rest: Int
    var amrap: Bool
    var cap: Int
}

public struct WorkoutDraft: Hashable, Sendable {
    public var name: String
    public var exercises: [DraftExercise]
    private var keySeq = 0
    private var tokenSeq = 0
    /// Each circuit's rounds before it went AMRAP, by token, to go back to.
    private var roundsBefore: [String: RoundsBefore] = [:]

    private struct RoundsBefore: Hashable, Sendable {
        var members: [Int]
        var sets: [Int: [DraftSet]]
    }

    /// Rest in 15 s steps, 0 to 900 (store.MaxRestSeconds).
    public static let maxRest = 900
    /// The time caps an AMRAP steps through, in minutes; 0 is none.
    public static let caps = [0, 3, 4, 5, 6, 7, 8, 9, 10, 12, 14, 15, 16, 18, 20, 25, 30, 35, 40, 45, 50, 60]

    /// A new workout: no name, one blank exercise.
    public init() {
        name = ""
        exercises = []
        exercises.append(blank())
    }

    /// A saved workout, or a copy of one (named "… copy").
    public init(_ t: Template, copy: Bool = false) {
        name = copy ? "\(t.name) copy" : t.name
        exercises = []
        for e in t.exercises { exercises.append(draftOf(e)) }
    }

    // MARK: - Building

    private mutating func nextKey() -> Int {
        keySeq += 1
        return keySeq
    }

    private mutating func newToken() -> String {
        tokenSeq += 1
        return "n\(tokenSeq)"
    }

    static func kgText(_ kg: Double) -> String {
        kg == 0 ? "" : Format.numberText(kg)
    }

    mutating func draftOf(_ e: Exercise) -> DraftExercise {
        let c = e.circuit ?? ""
        let amrap = !c.isEmpty && e.amrap == true
        return DraftExercise(
            id: nextKey(), name: e.name, rest: e.restSeconds, notes: e.notes ?? "",
            sets: e.sets.map { DraftSet(id: nextKey(), reps: String($0.reps), weight: Self.kgText($0.weightKg)) },
            fresh: false, circuit: c.isEmpty ? "" : "c\(c)", amrap: amrap, cap: amrap ? (e.capSeconds ?? 0) : 0
        )
    }

    /// An empty exercise: three sets of 8 at bodyweight, 2 min rest.
    public mutating func blank() -> DraftExercise {
        let id = nextKey()
        return DraftExercise(
            id: id, name: "", rest: 120, notes: "",
            sets: (0..<3).map { _ in DraftSet(id: nextKey(), reps: "8", weight: "") },
            fresh: true, circuit: "", amrap: false, cap: 0
        )
    }

    /// Adds a blank exercise at the end; its id, to open and focus it.
    @discardableResult
    public mutating func addExercise() -> Int {
        let e = blank()
        exercises.append(e)
        return e.id
    }

    /// Exercises read from text join the list; empty untouched ones give
    /// way, anything typed in is kept. Their ids, to open them.
    public mutating func fill(from parsed: ParsedTemplate) -> [Int] {
        var read: [DraftExercise] = []
        for e in parsed.exercises { read.append(draftOf(e)) }
        exercises = exercises.filter { !($0.fresh && $0.name.trimmingCharacters(in: .whitespaces).isEmpty) } + read
        if name.trimmingCharacters(in: .whitespaces).isEmpty, !parsed.name.isEmpty { name = parsed.name }
        return read.map(\.id)
    }

    /// What's been typed, without ids: two drafts with the same content are
    /// the same workout.
    public var snapshot: [String] {
        [name] + exercises.map { e in
            ([e.name, String(e.rest), e.notes, e.circuit, String(e.amrap), String(e.cap)] + e.sets.map { "\($0.reps)×\($0.weight)" })
                .joined(separator: "\u{1F}")
        }
    }

    public func index(of id: Int) -> Int? {
        exercises.firstIndex { $0.id == id }
    }

    // MARK: - Parsing and validation

    /// Whole reps, 1 to 100; nil otherwise.
    public static func parseReps(_ v: String) -> Int? {
        let t = v.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, t.allSatisfy(\.isASCIIDigit), let n = Int(t) else { return nil }
        return (1...100).contains(n) ? n : nil
    }

    /// kg, 0 for bodyweight; nil when not a weight we accept (over 1000, or
    /// not a 0.25 kg step).
    public static func parseWeight(_ v: String) -> Double? {
        let t = v.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".").lowercased()
        if t.isEmpty || t == "bw" { return 0 }
        guard isDecimal(t), let n = Double(t), n <= 1000 else { return nil }
        return abs(n * 4 - (n * 4).rounded()) < 1e-9 ? n : nil
    }

    public static func weightError(_ v: String) -> String {
        let t = v.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        if isDecimal(t), let n = Double(t), n > 1000 { return "Weight must be 1000 kg or less." }
        if isDecimal(t) { return "Use steps of 0.25 kg." }
        return "Enter kg, or leave empty for bodyweight."
    }

    /// Digits, optionally a point and more digits.
    static func isDecimal(_ t: String) -> Bool {
        let parts = t.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count <= 2, let whole = parts.first, !whole.isEmpty, whole.allSatisfy(\.isASCIIDigit) else { return false }
        return parts.count == 1 || (!parts[1].isEmpty && parts[1].allSatisfy(\.isASCIIDigit))
    }

    /// "2 min", "1 min 30 s", "45 s".
    public static func restText(_ s: Int) -> String {
        if s % 60 == 0 { return "\(s / 60) min" }
        return s > 60 ? "\(s / 60) min \(s % 60) s" : "\(s) s"
    }

    /// Every problem in the draft, in the order the form shows them.
    public func validate() -> [(field: DraftField, message: String)] {
        var out: [(DraftField, String)] = []
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if n.isEmpty { out.append((.name, "Give the workout a name.")) } else if n.count > 80 { out.append((.name, "Keep the name to 80 characters.")) }
        if exercises.isEmpty { out.append((.exercises, "Add at least one exercise.")) }
        for e in exercises {
            let en = e.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if en.isEmpty { out.append((.exerciseName(e.id), "Name this exercise.")) } else if en.count > 80 {
                out.append((.exerciseName(e.id), "Keep the name to 80 characters."))
            }
            for s in e.sets {
                if Self.parseReps(s.reps) == nil { out.append((.reps(exercise: e.id, set: s.id), "Reps must be a whole number from 1 to 100.")) }
                if Self.parseWeight(s.weight) == nil { out.append((.weight(exercise: e.id, set: s.id), Self.weightError(s.weight))) }
            }
        }
        return out
    }

    /// The error summary's name for a field: "Squat, set 2 weight".
    public func fieldName(_ f: DraftField) -> String {
        switch f {
        case .name: return "Name"
        case .exercises: return "Exercises"
        case .exerciseName(let id): return "Exercise \((index(of: id) ?? 0) + 1) name"
        case .reps(let e, let s), .weight(let e, let s):
            guard let i = index(of: e) else { return "Field" }
            let n = (exercises[i].sets.firstIndex { $0.id == s } ?? 0) + 1
            if case .reps = f { return "\(label(i)), set \(n) reps" }
            return "\(label(i)), set \(n) weight"
        }
    }

    /// The workout to save. Circuits are lettered in order.
    public func template(id: String) -> Template {
        let groups = circuits
        return Template(
            id: id, name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            exercises: exercises.enumerated().map { i, e in
                let g = groups.first { $0.contains(i) }
                let notes = e.notes.trimmingCharacters(in: .whitespacesAndNewlines)
                return Exercise(
                    name: e.name.trimmingCharacters(in: .whitespacesAndNewlines),
                    sets: e.sets.map { TargetSet(reps: Self.parseReps($0.reps) ?? 0, weightKg: Self.parseWeight($0.weight) ?? 0) },
                    restSeconds: e.rest,
                    notes: notes.isEmpty ? nil : notes,
                    circuit: g.map { $0.letter.lowercased() },
                    amrap: g != nil && e.amrap ? true : nil,
                    capSeconds: g != nil && e.amrap && e.cap > 0 ? e.cap : nil
                )
            },
            updatedAt: 0
        )
    }

    // MARK: - Reading it

    /// The name, or "Exercise 3" before it has one.
    public func label(_ i: Int) -> String {
        let n = exercises[i].name.trimmingCharacters(in: .whitespaces)
        return n.isEmpty ? "Exercise \(i + 1)" : n
    }

    /// The circuits in order, lettered A, B, C.
    public var circuits: [DraftCircuit] {
        var out: [DraftCircuit] = []
        var i = 0
        while i < exercises.count {
            let token = exercises[i].circuit
            var j = i + 1
            while !token.isEmpty, j < exercises.count, exercises[j].circuit == token { j += 1 }
            if !token.isEmpty { out.append(DraftCircuit(token: token, letter: Rounds.circuitLetter(out.count), start: i, end: j)) }
            i = j
        }
        return out
    }

    public func circuit(at i: Int) -> DraftCircuit? {
        circuits.first { $0.contains(i) }
    }

    /// "A2" in a circuit, else the plain position.
    public func position(_ i: Int) -> String {
        guard let g = circuit(at: i) else { return String(i + 1) }
        return "\(g.letter)\(i - g.start + 1)"
    }

    /// Exercise i and the next are in one circuit.
    public func linked(_ i: Int) -> Bool {
        i + 1 < exercises.count && !exercises[i].circuit.isEmpty && exercises[i].circuit == exercises[i + 1].circuit
    }

    /// One line for a closed exercise: "3 sets of 8 × 60 kg · 2 min rest".
    public func summary(_ i: Int) -> String {
        let e = exercises[i]
        guard !e.sets.isEmpty else { return "No sets" }
        let sets = e.sets.map { x -> String in
            guard let r = Self.parseReps(x.reps), let w = Self.parseWeight(x.weight) else { return "?" }
            return Format.setText(r, w)
        }
        let one = Set(sets).count == 1
        let g = circuit(at: i)
        let body: String
        if g != nil {
            body = one ? "\(sets[0]) each round" : sets.joined(separator: ", ")
        } else {
            body = one ? "\(sets.count) \(sets.count == 1 ? "set" : "sets") of \(sets[0])" : sets.joined(separator: ", ")
        }
        let rest: String
        if let g {
            rest = g.end - 1 == i ? "" : e.rest > 0 ? "\(Self.restText(e.rest)) rest after" : ""
        } else {
            rest = e.rest > 0 ? "\(Self.restText(e.rest)) rest" : ""
        }
        return rest.isEmpty ? body : "\(body) · \(rest)"
    }

    /// Some field of exercise `id` is in `errors`.
    public static func hasError(_ id: Int, in errors: [DraftField: String]) -> Bool {
        errors.keys.contains { $0.exercise == id }
    }

    // MARK: - Sets

    /// Pad (copying the last set) or trim exercise i to n sets.
    mutating func resize(_ i: Int, to n: Int) {
        while exercises[i].sets.count < n {
            let last = exercises[i].sets.last
            exercises[i].sets.append(DraftSet(id: nextKey(), reps: last?.reps ?? "8", weight: last?.weight ?? ""))
        }
        if exercises[i].sets.count > n { exercises[i].sets.removeLast(exercises[i].sets.count - n) }
    }

    public enum SetField: Sendable { case reps, weight }

    /// Types into set j. While every set matches, set 1 speaks for all.
    public mutating func setField(_ i: Int, set j: Int, _ field: SetField, _ value: String) {
        guard exercises.indices.contains(i), exercises[i].sets.indices.contains(j) else { return }
        exercises[i].fresh = false
        let kp: WritableKeyPath<DraftSet, String> = field == .reps ? \.reps : \.weight
        let sets = exercises[i].sets
        if j == 0, sets.count > 1, sets.allSatisfy({ $0[keyPath: kp] == sets[0][keyPath: kp] }) {
            for k in sets.indices { exercises[i].sets[k][keyPath: kp] = value }
        } else {
            exercises[i].sets[j][keyPath: kp] = value
        }
    }

    /// "bw" and "0" become empty; "80.0" becomes "80".
    public mutating func tidyWeight(_ i: Int, set j: Int) {
        guard exercises.indices.contains(i), exercises[i].sets.indices.contains(j) else { return }
        guard let w = Self.parseWeight(exercises[i].sets[j].weight) else { return }
        exercises[i].sets[j].weight = Self.kgText(w)
    }

    public mutating func addSet(_ i: Int) -> String {
        let last = exercises[i].sets.last
        exercises[i].sets.append(DraftSet(id: nextKey(), reps: last?.reps ?? "8", weight: last?.weight ?? ""))
        exercises[i].fresh = false
        return "Set \(exercises[i].sets.count) added."
    }

    public mutating func removeSet(_ i: Int, set j: Int) -> String? {
        guard exercises[i].sets.count > 1, exercises[i].sets.indices.contains(j) else { return nil }
        exercises[i].sets.remove(at: j)
        exercises[i].fresh = false
        return "Set \(j + 1) removed. \(exercises[i].sets.count) left."
    }

    /// A known name on an untouched exercise brings its last sets (and, out
    /// of a circuit, its rest).
    public mutating func pickName(_ i: Int, from suggestions: [ExerciseSuggestion]) -> String? {
        guard exercises.indices.contains(i), exercises[i].fresh else { return nil }
        let typed = exercises[i].name.trimmingCharacters(in: .whitespaces).lowercased()
        guard let sug = suggestions.first(where: { $0.name.lowercased() == typed }), let s0 = sug.sets.first else { return nil }
        exercises[i].sets = sug.sets.map { DraftSet(id: nextKey(), reps: String($0.reps), weight: Self.kgText($0.weightKg)) }
        exercises[i].fresh = false
        if let g = circuit(at: i) {
            // In a circuit the rounds and rest belong to the circuit.
            resize(i, to: exercises[g.start == i ? i + 1 : g.start].sets.count)
        } else {
            exercises[i].rest = sug.restSeconds
        }
        let at = s0.weightKg == 0 ? "BW" : "\(Format.weight(s0.weightKg)) kg"
        return "Filled in from \(sug.lastAt != 0 ? "last time" : "your other workouts"): \(sug.sets.count) × \(s0.reps) at \(at)."
    }

    /// Rest in 15 s steps, 0 to 900.
    public mutating func stepRest(_ i: Int, _ d: Int) {
        exercises[i].rest = max(0, min(Self.maxRest, exercises[i].rest + d * 15))
    }

    // MARK: - Circuits

    /// Repair circuits after a move or removal: a token split into two runs
    /// becomes two circuits, and a circuit of one goes back to straight sets
    /// (with a real rest, if it had none as a link in the chain).
    mutating func normalize() {
        var seen = Set<String>()
        var i = 0
        while i < exercises.count {
            let token = exercises[i].circuit
            var j = i + 1
            while !token.isEmpty, j < exercises.count, exercises[j].circuit == token { j += 1 }
            if !token.isEmpty {
                let fresh = seen.contains(token) ? newToken() : token
                seen.insert(fresh)
                for k in i..<j { exercises[k].circuit = j - i > 1 ? fresh : "" }
                if j - i == 1, exercises[i].rest == 0 { exercises[i].rest = 120 }
            }
            i = j
        }
        // AMRAP belongs to circuits: straight sets lose it.
        for k in exercises.indices {
            if exercises[k].circuit.isEmpty { exercises[k].amrap = false }
            if !exercises[k].amrap { exercises[k].cap = 0 }
        }
    }

    /// Join exercise i and the next into a circuit, or into the circuit
    /// either is already in. The newcomer takes the circuit's rounds (or
    /// AMRAP); the rest between rounds stays with the circuit's last.
    public mutating func linkNext(_ i: Int) -> String? {
        guard i + 1 < exercises.count, !linked(i) else { return nil }
        let ga = circuit(at: i)
        let gb = circuit(at: i + 1)
        let a = exercises[i]
        let b = exercises[i + 1]
        let rounds = ga != nil ? a.sets.count : gb != nil ? b.sets.count : a.sets.count
        let amrap = ga != nil ? a.amrap : gb != nil ? b.amrap : false
        let cap = ga != nil ? a.cap : gb != nil ? b.cap : 0
        let token = !a.circuit.isEmpty ? a.circuit : !b.circuit.isEmpty ? b.circuit : newToken()
        let roundRest = a.rest
        let end = gb?.end ?? i + 2
        let start = ga?.start ?? i
        let letter = Rounds.circuitLetter(circuits.filter { $0.start < start }.count)
        for k in start..<end { exercises[k].circuit = token }
        exercises[i].rest = 0
        // Extending a circuit: its round rest moves to the new end.
        if ga != nil, gb == nil { exercises[i + 1].rest = roundRest }
        var changed: [String] = []
        for k in start..<end {
            exercises[k].amrap = amrap
            exercises[k].cap = cap
            if exercises[k].sets.count != rounds {
                resize(k, to: rounds)
                changed.append(label(k))
            }
            exercises[k].fresh = false
        }
        let count = amrap ? "as many rounds as possible" : Format.roundsText(rounds)
        var msg = "\(label(i)) and \(label(i + 1)) linked in circuit \(letter), \(count)."
        if !changed.isEmpty {
            msg += " \(changed.joined(separator: " and ")) now \(amrap ? "one set a round" : Format.roundsText(rounds)), to match."
        }
        return msg
    }

    /// Split the circuit between exercise i and the next.
    public mutating func unlink(_ i: Int) -> String? {
        guard let g = circuit(at: i), linked(i) else { return nil }
        let roundRest = exercises[g.end - 1].rest
        let token = newToken()
        for k in (i + 1)..<g.end { exercises[k].circuit = token }
        exercises[i].rest = roundRest // the left part now ends here
        let msg = "Unlinked \(label(i)) from \(label(i + 1))."
        normalize()
        return msg
    }

    /// A circuit's rounds, 1 to Rounds.maxRounds.
    public mutating func setRounds(_ g: DraftCircuit, _ n: Int) -> String? {
        guard (1...Rounds.maxRounds).contains(n) else { return nil }
        for k in g.start..<g.end {
            resize(k, to: n)
            exercises[k].fresh = false
        }
        return "Circuit \(g.letter): \(Format.roundsText(n))."
    }

    /// Make a circuit as many rounds as possible, or a set number again.
    /// AMRAP keeps one set per exercise: the target for every round. Going
    /// back restores the rounds as they were, unless that target changed.
    public mutating func setAmrap(_ g: DraftCircuit, _ on: Bool) -> String {
        let members = Array(g.start..<g.end)
        let ids = members.map { exercises[$0].id }
        if on {
            roundsBefore[g.token] = RoundsBefore(members: ids, sets: Dictionary(uniqueKeysWithValues: members.map { (exercises[$0].id, exercises[$0].sets) }))
        }
        let saved = roundsBefore[g.token]
        let before = !on && saved?.members == ids ? saved?.sets : nil
        let n = on ? 1 : (before?[ids[0]]?.count ?? 3)
        if !on { roundsBefore[g.token] = nil }
        for k in members {
            let e = exercises[k]
            let was = before?[e.id]
            let same = was.map { $0.count == n && $0[0].reps == e.sets.first?.reps && $0[0].weight == e.sets.first?.weight } ?? false
            exercises[k].amrap = on
            if !on { exercises[k].cap = 0 }
            if !on, same, let was {
                exercises[k].sets = was.map { DraftSet(id: nextKey(), reps: $0.reps, weight: $0.weight) }
            } else {
                resize(k, to: n)
            }
            exercises[k].fresh = false
        }
        return "Circuit \(g.letter): \(on ? "as many rounds as possible" : Format.roundsText(n))."
    }

    /// Step an AMRAP's time cap to the next one in `caps`.
    public mutating func stepCap(_ g: DraftCircuit, _ dir: Int) -> String? {
        let m = exercises[g.start].cap / 60
        let next = dir > 0 ? Self.caps.first { $0 > m } : Self.caps.last { $0 < m }
        guard let next else { return nil }
        for k in g.start..<g.end {
            exercises[k].cap = next * 60
            exercises[k].fresh = false
        }
        return "Circuit \(g.letter): \(next != 0 ? "\(next) minute cap" : "no time cap, until you end it")."
    }

    // MARK: - Moving and removing

    /// Moving exercise i one place in `dir` does something.
    public func canMove(_ i: Int, _ dir: Int) -> Bool {
        dir < 0 ? i > 0 : i < exercises.count - 1
    }

    /// Move an exercise one place. Inside a circuit it swaps with its
    /// neighbour; at the circuit's edge it steps out to straight sets. A
    /// straight exercise hops over a whole circuit rather than into it.
    public mutating func move(_ i: Int, _ dir: Int) -> String? {
        guard exercises.indices.contains(i), exercises.indices.contains(i + dir) else { return nil }
        let g = circuit(at: i)
        let edge = g.map { dir < 0 ? i == $0.start : i == $0.end - 1 } ?? false
        if let g, edge {
            // Leaving: the round rest stays with the circuit's end.
            if i == g.end - 1, g.count > 2 { exercises[i - 1].rest = exercises[i].rest }
            let name = label(i)
            exercises[i].circuit = ""
            if exercises[i].rest == 0 { exercises[i].rest = 120 }
            normalize()
            return "\(name) moved out of circuit \(g.letter)."
        } else if let g {
            let j = i + dir
            // The last exercise's rest is the circuit's round rest: it stays put.
            if j == g.end - 1 || i == g.end - 1 {
                let r = exercises[i].rest
                exercises[i].rest = exercises[j].rest
                exercises[j].rest = r
            }
            exercises.swapAt(i, j)
            return "\(label(j)) moved to \(position(j))."
        } else {
            let ng = circuit(at: i + dir)
            let j = ng.map { dir < 0 ? $0.start : $0.end - 1 } ?? i + dir
            let a = exercises.remove(at: i)
            exercises.insert(a, at: j)
            return "\(label(j)) moved to \(j + 1) of \(exercises.count)."
        }
    }

    /// Drag and drop: exercise `from` lands before `to` (List.onMove's
    /// offset). Dropped between two exercises of a circuit, it joins that
    /// circuit; anywhere else it's straight sets. The circuit it left keeps
    /// its round rest on its last exercise.
    public mutating func moveExercise(from: Int, to: Int) -> String? {
        guard exercises.indices.contains(from), (0...exercises.count).contains(to), to != from, to != from + 1 else { return nil }
        let old = circuit(at: from)
        let wasEnd = old.map { from == $0.end - 1 } ?? false
        if let old, wasEnd, old.count > 2 { exercises[from - 1].rest = exercises[from].rest }
        var e = exercises.remove(at: from)
        let dest = to > from ? to - 1 : to
        let before = dest > 0 ? exercises[dest - 1] : nil
        let after = dest < exercises.count ? exercises[dest] : nil
        var joined: String?
        if let before, let after, !before.circuit.isEmpty, before.circuit == after.circuit {
            if e.circuit != before.circuit || wasEnd { e.rest = 0 }
            e.circuit = before.circuit
            e.amrap = before.amrap
            e.cap = before.cap
            e.fresh = false
            exercises.insert(e, at: dest)
            resize(dest, to: before.sets.count)
            joined = circuit(at: dest)?.letter
        } else {
            e.circuit = ""
            e.amrap = false
            e.cap = 0
            if e.rest == 0 { e.rest = 120 }
            exercises.insert(e, at: dest)
        }
        normalize()
        let name = label(dest)
        if let joined { return "\(name) moved into circuit \(joined), at \(position(dest))." }
        if let old { return "\(name) moved out of circuit \(old.letter), to \(dest + 1) of \(exercises.count)." }
        return "\(name) moved to \(dest + 1) of \(exercises.count)."
    }

    /// Removes exercise i; undo puts every link back as it was.
    public mutating func remove(_ i: Int) -> RemovedExercise? {
        guard exercises.indices.contains(i) else { return nil }
        let before = Dictionary(uniqueKeysWithValues: exercises.map { ($0.id, Links(circuit: $0.circuit, rest: $0.rest, amrap: $0.amrap, cap: $0.cap)) })
        let lbl = label(i)
        if let g = circuit(at: i), i == g.end - 1, g.count > 2 { exercises[i - 1].rest = exercises[i].rest }
        let e = exercises.remove(at: i)
        normalize()
        return RemovedExercise(exercise: e, index: i, label: lbl, before: before)
    }

    public mutating func undo(_ r: RemovedExercise) {
        exercises.insert(r.exercise, at: min(r.index, exercises.count))
        for k in exercises.indices {
            guard let b = r.before[exercises[k].id] else { continue }
            exercises[k].circuit = b.circuit
            exercises[k].rest = b.rest
            exercises[k].amrap = b.amrap
            exercises[k].cap = b.cap
        }
    }
}

extension Character {
    fileprivate var isASCIIDigit: Bool { isASCII && isNumber }
}
