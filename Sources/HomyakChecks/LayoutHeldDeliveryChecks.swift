import AppKit
import LayoutModule

private final class HeldDeliveryFixture {
    let table: LayoutTable
    var state = LayoutTypingState(report: { _ in })
    var correction: LayoutCorrection?
    var language: LayoutLanguage
    var text = "на "
    var counts = LayoutReplayCounts()
    var reports: [LayoutLogEvent] = []
    init(table: LayoutTable, input: String, language: LayoutLanguage) throws {
        self.table = table
        self.language = language
        for stroke in try require(table.strokes(for: "на ", in: .russian)) {
            state.keyDown(stroke.code, flags: stroke.flags, table: table, language: .russian)
        }
        state.resetForLayoutSwitch(via: .own)
        try type(input)
        let word = try require(state.keyDown(49, flags: [], table: table, language: language))
        correction = state.correction(word: word, boundary: LayoutReplayStroke(LayoutStroke(49), text: " "), now: 0)
    }
    func type(_ value: String) throws {
        for stroke in try require(table.strokes(for: value, in: language)) {
            state.keyDown(stroke.code, flags: stroke.flags, table: table, language: language)
            text += table.string([stroke], in: language)
        }
    }
    func held(_ item: LayoutReplayStroke, delivered: Bool) -> Bool {
        LayoutHeldInputDelivery.deliver(item, state: &state, correction: &correction, send: { item in
            guard delivered else { return false }
            self.text += item.text ?? self.table.string([item.stroke], in: self.language)
            return true
        }, report: { reports.append($0) })
    }
    func apply() {
        guard let plan = correction else { return }
        let target = plan.target(from: language)
        check(plan.perform(table: table, target: target, select: { true }, send: { item in
            self.counts.posted(code: item.stroke.code, text: item.text)
            if item.stroke.code == 51 { if !self.text.isEmpty { self.text.removeLast() } }
            else { self.text += item.text ?? self.table.string([item.stroke], in: target) }
            return true
        }))
        state.correctionCompleted(plan, from: language, table: table)
        language = target
        correction = nil
    }
    func cleared() {
        check(correction == nil, "undelivered held input cancels the active correction")
        check(state.strokes.isEmpty && state.word.strokes.isEmpty && state.word.undo == nil)
        check(state.manualReplacement(current: language, table: table) == nil, "Option cannot use undelivered input or an old undo")
        expectEqual(reports.map(\.rawValue), ["held input: delivery refused"])
    }
    func nextWord() throws {
        let before = text
        language = .russian
        try type(" денег")
        let replacement = try require(state.manualReplacement(current: language, table: table))
        var deletions = 0
        check(replacement.perform(table: table, select: { _ in true }, send: { stroke in
            if stroke.code == 51 { deletions += 1; self.text.removeLast() }
            else { self.text += self.table.string([stroke], in: .english) }
            return true
        }, sendText: { _, text in self.text += text; return true }))
        expectEqual(deletions, 5)
        expectEqual(text, before + " ltytu")
    }
}

func layoutHeldDeliveryChecks(table: LayoutTable) throws {
    for delivered in [false, true] {
        let insertion = try HeldDeliveryFixture(table: table, input: "соображет", language: .russian)
        let original = try require(insertion.correction).word
        var time: TimeInterval = 0.05
        let result = LayoutTypoFix.replacement(original, current: .russian, table: table, enabled: true, prepareInsertion: {
            check(insertion.correction?.release(now: time) == true)
            guard insertion.held(LayoutReplayStroke(LayoutStroke(49), text: " "), delivered: delivered), insertion.correction != nil else { return nil }
            return time + LayoutTypoFix.insertionInterval
        }, deadline: 0.04, now: { time }) { text, _ in
            time += 0.0001
            return text == "соображает"
        }
        if let fixed = result.strokes { insertion.correction?.fixTypo(with: fixed) }
        insertion.apply()
        if delivered {
            check(result.strokes != nil)
            expectEqual(insertion.text, "на соображает ")
            expectEqual(insertion.counts.deletions, 10)
            expectEqual(insertion.counts.characters, 11)
            check(insertion.state.manualReplacement(current: .russian, table: table) != nil)
            check(insertion.reports.isEmpty)
        } else {
            check(result.strokes == nil)
            expectEqual(insertion.text, "на соображет")
            expectEqual(insertion.counts.deletions, 0)
            insertion.cleared()
            try insertion.nextWord()
        }

        let late = try HeldDeliveryFixture(table: table, input: "gjkjdbye", language: .english)
        check(late.correction?.release(now: 0.04) == true)
        _ = late.held(LayoutReplayStroke(LayoutStroke(49), text: " "), delivered: delivered)
        if delivered {
            for stroke in try require(table.strokes(for: "ltytu", in: .english)) {
                late.correction?.append(LayoutReplayStroke(stroke))
                try late.type(table.string([stroke], in: .english))
            }
        }
        late.apply()
        expectEqual(late.text, delivered ? "на половину денег" : "на gjkjdbye")
        expectEqual(late.counts.deletions, delivered ? 14 : 0)
        expectEqual(late.counts.characters, delivered ? 14 : 0)
        if !delivered { late.cleared(); try late.nextWord() }
        else { check(late.reports.isEmpty) }

        let queued = try HeldDeliveryFixture(table: table, input: "gjkjdbye", language: .english)
        check(queued.correction?.release(now: 0.04) == true)
        check(queued.held(LayoutReplayStroke(LayoutStroke(49), text: " "), delivered: true))
        var queue = LayoutEventQueue<LayoutReplayStroke>()
        let target = LayoutEventTarget(pid: 1, generation: 0)
        let operation = queue.begin(target: target)
        for stroke in try require(table.strokes(for: "ltytu", in: .english)) { check(queue.append(LayoutReplayStroke(stroke))) }
        for item in try require(queue.finish(operation: operation, current: target)) {
            queued.state.keyDown(item.stroke.code, flags: item.stroke.flags, table: table, language: .english)
            queued.correction?.append(item)
            if !queued.held(item, delivered: delivered) { break }
        }
        queued.apply()
        expectEqual(queued.text, delivered ? "на половину денег" : "на gjkjdbye ")
        expectEqual(queued.counts.deletions, delivered ? 14 : 0)
        expectEqual(queued.counts.characters, delivered ? 14 : 0)
        if !delivered { queued.cleared(); try queued.nextWord() }
        else { check(queued.reports.isEmpty) }

        let completed = try HeldDeliveryFixture(table: table, input: "gjkjdbye", language: .english)
        completed.apply()
        expectEqual(completed.counts.deletions, 8)
        expectEqual(completed.counts.characters, 8)
        check(completed.state.word.undo != nil)
        _ = completed.held(LayoutReplayStroke(LayoutStroke(49), text: " "), delivered: delivered)
        expectEqual(completed.text, delivered ? "на половину " : "на половину")
        if !delivered { completed.cleared(); try completed.nextWord() }
        else {
            let undo = try require(completed.state.manualReplacement(current: .russian, table: table))
            var counts = LayoutReplayCounts()
            check(undo.perform(table: table, select: { _ in true }, send: { counts.posted(code: $0.code, text: nil); return true }, sendText: { counts.posted(code: $0.code, text: $1); return true }))
            expectEqual(counts.deletions, 9)
            expectEqual(counts.characters, 9)
            check(completed.reports.isEmpty)
        }
    }
    var outcomes = LayoutReplayCounts()
    outcomes.posted(code: 51, text: nil)
    outcomes.posted(code: 0, text: "я")
    outcomes.posted(code: 49, text: " ")
    expectEqual(LayoutDiagnostics.outcomeMessage(.applied, counts: outcomes, bundleID: "test.editor"), "correction: applied deletions=1 characters=2 bundle=test.editor")
    for failure in LayoutReplayFailure.allCases {
        expectEqual(LayoutDiagnostics.outcomeMessage(failure.correctionEvent, counts: LayoutReplayCounts(), bundleID: nil), "correction: failed " + failure.rawValue + " deletions=0 characters=0 bundle=unknown")
    }
    try heldUndoResetChecks(table: table)

}

private func heldUndoResetChecks(table: LayoutTable) throws {
    func type(_ text: String, language: LayoutLanguage, state: inout LayoutTypingState) throws {
        for stroke in try require(table.strokes(for: text, in: language)) {
            state.keyDown(stroke.code, flags: stroke.flags, table: table, language: language)
        }
    }
    var states: [(LayoutTypingState, LayoutLanguage)] = []
    for (original, fixed) in [("конкрето", "конкретно"), ("конкрктно", "конкретно")] {
        var state = LayoutTypingState(report: { _ in })
        try type(original + " ", language: .russian, state: &state)
        var plan = LayoutCorrection(word: try require(table.strokes(for: original, in: .russian)), boundary: LayoutReplayStroke(LayoutStroke(49)), now: 0)
        plan.fixTypo(with: try require(table.strokes(for: fixed, in: .russian)))
        state.correctionCompleted(plan, from: .russian, table: table)
        states.append((state, .russian))
    }
    var mixed = LayoutTypingState(report: { _ in })
    try type("d", language: .english, state: &mixed)
    mixed.resetForLayoutSwitch(via: .unicode)
    try type("ошел", language: .russian, state: &mixed)
    let candidate = try require(mixed.mixedWord(current: .russian, table: table))
    try type(" ", language: .russian, state: &mixed)
    mixed.correctionCompleted(candidate.correction(boundary: LayoutReplayStroke(LayoutStroke(49)), now: 0), from: .english, table: table)
    states.append((mixed, .russian))
    var manual = LayoutTypingState(report: { _ in })
    try type("приветб", language: .russian, state: &manual)
    let replacement = try require(manual.manualReplacement(current: .russian, table: table, known: { $0 == "привет" && $1 == .russian }))
    manual.manualCompleted(replacement, table: table)
    states.append((manual, .russian))
    for (initial, language) in states {
        var state = initial
        check(state.manualReplacement(current: language, table: table) != nil)
        var correction: LayoutCorrection?
        check(!LayoutHeldInputDelivery.deliver(LayoutStroke(49), state: &state, correction: &correction, send: { _ in false }, report: { _ in }))
        check(state.manualReplacement(current: language, table: table) == nil)
        check(state.word.undo == nil && state.strokes.isEmpty)
    }
}
