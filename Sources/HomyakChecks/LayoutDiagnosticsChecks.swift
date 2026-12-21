import AppKit
import LayoutModule

func layoutDiagnosticsChecks() {
    expectEqual(LayoutLogEvent.toggle.rawValue, "option: toggle word")
    var counts = LayoutReplayCounts()
    for _ in 0..<3 { counts.posted(code: 51, text: nil) }
    counts.posted(code: 0, text: "a")
    counts.posted(code: 11, text: "b")
    counts.posted(code: 49, text: " ")
    expectEqual(counts.deletions, 3)
    expectEqual(counts.characters, 3)
    counts.posted(code: 49, text: nil)
    expectEqual(counts.characters, 4)
    counts.posted(code: 0, text: "👩🏽‍💻")
    expectEqual(counts.characters, 5)
    var diagnostics = LayoutDiagnostics()
    var logged: [LayoutLogEvent] = []
    for _ in 0..<20 { diagnostics.updateInactive(.secure) { logged.append($0) } }
    expectEqual(logged, [.secure])
    diagnostics.updateInactive(.recording) { logged.append($0) }
    diagnostics.updateInactive(nil) { logged.append($0) }
    diagnostics.updateInactive(.recording) { logged.append($0) }
    expectEqual(logged, [.secure, .recording, .recording])
    var gesture = OptionGesture()
    check(!gesture.flags([.maskAlternate, .maskShift], keyCode: 58))
    check(!gesture.flags([], keyCode: 58))
    expectEqual(gesture.rejection, .otherModifier)
    check(!gesture.flags(.maskAlternate, keyCode: 58))
    gesture.cancel()
    check(!gesture.flags([], keyCode: 58))
    expectEqual(gesture.rejection, .notSingle)
    var deadlines = LayoutBusyWatchdog()
    let first = deadlines.begin(now: 10)
    check(!deadlines.expire(id: first, now: 10.999))
    check(deadlines.expire(id: first, now: 11))
    check(!deadlines.expire(id: first, now: 11.001))
    let next = deadlines.begin(now: 11.1)
    check(!deadlines.expire(id: first, now: 13))
    check(!deadlines.expire(id: next, now: 12.099))
    check(deadlines.expire(id: next, now: 12.1))
    var overlap = LayoutBusyWatchdog()
    var selection = LayoutSelectionGate()
    selection.begin(generation: 1)
    let selectionTimer = overlap.begin(now: 0)
    check(selection.cancel(generation: 1))
    check(selection.pending)
    let correctionTimer = overlap.begin(now: 0.9, continuing: selection.pending)
    expectEqual(correctionTimer, selectionTimer)
    check(overlap.expire(id: selectionTimer, now: 1))
    selection.finish()
    check(!selection.pending)
    let freshTimer = overlap.begin(now: 1.1)
    check(!overlap.expire(id: selectionTimer, now: 2.2))
    check(overlap.expire(id: freshTimer, now: 2.2))
    var cancelled = LayoutSelectionGate()
    cancelled.begin(generation: 1)
    let cancelledID = cancelled.id
    check(cancelled.cancel(generation: 1))
    check(!cancelled.prepare(id: cancelledID, generation: 2))
    check(!cancelled.pending)
    expectEqual(LayoutInputAdmission.action(type: .flagsChanged, code: 58, busy: cancelled.pending, selection: cancelled.pending), .normal)
    check(cancelled.begin(generation: 2))
    let freshID = cancelled.id
    check(!cancelled.prepare(id: cancelledID, generation: 2))
    check(!cancelled.finish(id: cancelledID))
    check(cancelled.pending)
    check(cancelled.prepare(id: freshID, generation: 2))
    check(cancelled.finish(id: freshID))
    check(!cancelled.pending)
    var queue = LayoutEventQueue<UInt16>()
    var gate = LayoutSelectionGate()
    var watchdog = LayoutBusyWatchdog()
    let target = LayoutEventTarget(pid: 100, generation: 1)
    let operation = queue.begin(target: target, trigger: 49)
    check(queue.append(0))
    gate.begin(generation: 1)
    let id = watchdog.begin(now: 0)
    check(watchdog.expire(id: id, now: 1))
    let released = queue.finishProcessed(operation: operation, current: target)
    gate.finish()
    check(!queue.isPending && !gate.pending)
    expectEqual(released?.trigger, 49)
    expectEqual(released?.events, [0])
    check(queue.finish(operation: operation, current: target) == nil)
}

func layoutShapeChecks(table: LayoutTable) throws {
    let secret = "щжэ"
    let keys = try require(table.strokes(for: secret, in: .russian))
    let context = LayoutWordShapeContext(startKnown: true, backspaces: 2)
    var messages: [String] = []
    let initial = LayoutCorrection(word: keys, boundary: LayoutReplayStroke(LayoutStroke(49)), now: 0)
    expectEqual(initial.shapeMessage(kind: .layout, table: table, target: .english, context: context), "correction: shape kind=layout wordKeys=3 resultChars=3 boundary=space released=false tailKeys=0 tailBoundaries=0 startKnown=true backspaces=2 deletions=3 characters=3")
    for kind in LayoutCorrectionKind.allCases {
        for (boundary, boundaryClass) in [(LayoutReplayStroke(LayoutStroke(49)), "space"), (LayoutReplayStroke(LayoutStroke(43), text: ","), "punct"), (LayoutReplayStroke(LayoutStroke(36)), "return"), (LayoutReplayStroke(LayoutStroke(48)), "tab"), (LayoutReplayStroke(LayoutStroke(0)), "none")] {
            for released in [false, true] {
                var plan = LayoutCorrection(word: keys, boundary: boundary, now: 0)
                if kind == .typo { plan.fixTypo(with: Array(keys.dropLast())) }
                if released {
                    _ = plan.release(now: 1)
                    plan.append(LayoutReplayStroke(keys[0], text: "👩🏽‍💻"))
                    plan.append(LayoutReplayStroke(LayoutStroke(49), text: " "))
                }
                if plan.cancelled { continue }
                let message = plan.shapeMessage(kind: kind, table: table, target: .english, context: context)
                messages.append(message)
                check(message.contains("kind=\(kind.rawValue) "))
                check(message.contains("boundary=\(boundaryClass) released=\(released) "))
                var actual = LayoutReplayCounts()
                check(plan.perform(table: table, target: .english, select: { true }, send: { item in
                    actual.posted(code: item.stroke.code, text: item.text)
                    return true
                }))
                expectEqual(plan.plannedCounts(table: table, target: .english), actual)
                check(message.hasSuffix("deletions=\(actual.deletions) characters=\(actual.characters)"))
                check(LayoutDiagnostics.outcomeMessage(.applied, counts: actual, bundleID: nil).contains("deletions=\(actual.deletions) characters=\(actual.characters)"))
            }
        }
    }
    var backspaces: [String] = []
    var state = LayoutTypingState(report: { _ in }, reportBackspace: { backspaces.append($0.message) })
    state.resumeAtWordStart()
    for stroke in keys { state.keyDown(stroke.code, flags: stroke.flags, table: table, language: .russian) }
    state.keyDown(51, flags: [], table: table, language: .russian)
    expectEqual(backspaces.last, "backspace: deleted=letter wordBefore=3 wordAfter=2 context=letter blockPrefix=false contextLimit=false")
    expectEqual(state.wordShapeContext.backspaces, 1)
    check(state.wordShapeContext.startKnown)
    state.keyDown(49, flags: [], table: table, language: .russian)
    expectEqual(state.wordShapeContext.backspaces, 0)
    state.keyDown(51, flags: [], table: table, language: .russian)
    expectEqual(backspaces.last, "backspace: deleted=space wordBefore=0 wordAfter=0 context=letter blockPrefix=true contextLimit=true")
    expectEqual(state.wordShapeContext.backspaces, 2)
    state.reset()
    state.keyDown(51, flags: [], table: table, language: .russian)
    expectEqual(backspaces.last, "backspace: deleted=none wordBefore=0 wordAfter=0 context=none blockPrefix=false contextLimit=false")
    state.keyDown(43, flags: [], table: table, language: .english)
    state.keyDown(51, flags: [], table: table, language: .english)
    check(backspaces.last?.contains("deleted=punct") == true)
    state.keyDown(18, flags: [], table: table, language: .english)
    state.keyDown(51, flags: [], table: table, language: .english)
    check(backspaces.last?.contains("deleted=other") == true)
    state.reset()
    for stroke in try require(table.strokes(for: "a a", in: .english)) { state.keyDown(stroke.code, flags: stroke.flags, table: table, language: .english) }
    state.keyDown(51, flags: [], table: table, language: .english)
    expectEqual(backspaces.last, "backspace: deleted=letter wordBefore=1 wordAfter=0 context=boundary blockPrefix=false contextLimit=false")
    messages += backspaces
    func verifyToggle(_ replacement: LayoutReplacement, branch: LayoutToggleBranch) {
        expectEqual(replacement.diagnosticBranch, branch)
        let message = replacement.shapeMessage(table: table)
        messages.append(message)
        var actual = LayoutReplayCounts()
        check(replacement.perform(table: table, select: { _ in true }, send: { actual.posted(code: $0.code, text: nil); return true }, sendText: { actual.posted(code: $0.code, text: $1); return true }))
        expectEqual(replacement.plannedCounts(table: table), actual)
        check(message.hasSuffix("deletions=\(actual.deletions) characters=\(actual.characters)"))
        check(LayoutDiagnostics.outcomeMessage(.toggleApplied, counts: actual, bundleID: nil).contains("deletions=\(actual.deletions) characters=\(actual.characters)"))
    }
    func typing(_ text: String, language: LayoutLanguage = .russian) throws -> LayoutTypingState {
        var typing = LayoutTypingState(report: { _ in })
        for stroke in try require(table.strokes(for: text, in: language)) { typing.keyDown(stroke.code, flags: stroke.flags, table: table, language: language) }
        return typing
    }
    var prefixed = try typing("." + secret)
    let prefixedContext = prefixed.wordShapeContext
    let prefixedWord = try require(prefixed.keyDown(49, flags: [], table: table, language: .russian))
    let prefixedPlan = prefixed.correction(word: prefixedWord, boundary: LayoutReplayStroke(LayoutStroke(49)), now: 0)
    check(!prefixedPlan.startKnown)
    let prefixedMessage = prefixedPlan.shapeMessage(kind: .layout, table: table, target: .english, context: prefixedContext)
    messages.append(prefixedMessage)
    check(prefixedMessage.contains("startKnown=false "))
    let commandWord = try require(table.strokes(for: ".", in: .russian))
    let command = LayoutCorrection(word: commandWord, boundary: LayoutReplayStroke(keys[0], text: "a"), now: 0)
    let commandMessage = command.shapeMessage(kind: .command, table: table, target: .english, context: context)
    messages.append(commandMessage)
    expectEqual(commandMessage, "correction: shape kind=command wordKeys=1 resultChars=1 boundary=none released=false tailKeys=0 tailBoundaries=0 startKnown=true backspaces=2 deletions=1 characters=1")
    let early = LayoutCorrection(word: Array(keys.dropLast()), boundary: LayoutReplayStroke(keys.last!), now: 0)
    let earlyMessage = early.shapeMessage(kind: .early, table: table, target: .english, context: context)
    messages.append(earlyMessage)
    expectEqual(earlyMessage, "correction: shape kind=early wordKeys=2 resultChars=2 boundary=none released=false tailKeys=0 tailBoundaries=0 startKnown=true backspaces=2 deletions=2 characters=2")
    for (text, branch): (String, LayoutToggleBranch) in [("щжэ", .word), ("\"", .quotes), (",", .boundaries)] {
        let state = try typing(text)
        verifyToggle(try require(state.manualReplacement(current: .russian, table: table)), branch: branch)
    }
    var undo = try typing(secret + " ")
    undo.corrected(keys, from: .english, space: true)
    let undoReplacement = try require(undo.manualReplacement(current: .russian, table: table))
    verifyToggle(undoReplacement, branch: .undo)
    expectEqual(undoReplacement.shapeMessage(table: table), "toggle: shape branch=undo wordKeys=3 tailKeys=0 trailingSpace=true deletions=4 characters=4")
    let typoKeys = try require(table.strokes(for: "щжэщ", in: .russian))
    var typo = LayoutCorrection(word: typoKeys, boundary: LayoutReplayStroke(LayoutStroke(49)), now: 0)
    typo.fixTypo(with: keys)
    var typoState = try typing("щжэщ ")
    typoState.correctionCompleted(typo, from: .russian, table: table)
    let typoUndo = try require(typoState.manualReplacement(current: .russian, table: table))
    verifyToggle(typoUndo, branch: .typoUndo)
    expectEqual(typoUndo.wordDeletionCount, 3)
    expectEqual(typoUndo.plannedCounts(table: table).deletions, 4)
    expectEqual(typoUndo.plannedCounts(table: table).characters, 5)
    let mixedKeys = try require(table.strokes(for: "фыв", in: .russian))
    var mixed = LayoutTypingState(report: { _ in })
    mixed.resumeAtWordStart()
    mixed.keyDown(mixedKeys[0].code, flags: mixedKeys[0].flags, table: table, language: .russian)
    mixed.keyDown(51, flags: [], table: table, language: .russian)
    mixed.keyDown(mixedKeys[0].code, flags: mixedKeys[0].flags, table: table, language: .russian)
    mixed.resetForLayoutSwitch(via: .unicode)
    check(mixed.wordShapeContext.startKnown)
    expectEqual(mixed.wordShapeContext.backspaces, 1)
    for key in mixedKeys.dropFirst() { mixed.keyDown(key.code, flags: key.flags, table: table, language: .english) }
    let mixedWord = try require(mixed.mixedWord(current: .english, table: table))
    let mixedPlan = mixedWord.correction(boundary: LayoutReplayStroke(LayoutStroke(49)), now: 0)
    messages.append(mixedPlan.shapeMessage(kind: .mixed, table: table, target: .english, context: mixed.wordShapeContext))
    mixed.keyDown(49, flags: [], table: table, language: .english)
    mixed.correctionCompleted(mixedPlan, from: .russian, table: table)
    verifyToggle(try require(mixed.manualReplacement(current: .english, table: table)), branch: .mixedUndo)
    var punctuation = try typing("приветб")
    let punctuationReplacement = try require(punctuation.manualReplacement(current: .russian, table: table, known: { text, _ in text == "привет" }))
    verifyToggle(punctuationReplacement, branch: .punctuation)
    punctuation.manualCompleted(punctuationReplacement, table: table)
    verifyToggle(try require(punctuation.manualReplacement(current: .russian, table: table)), branch: .manualTailUndo)
    var suffix = LayoutCorrection(word: keys, boundary: LayoutReplayStroke(LayoutStroke(43), text: ","), now: 0)
    suffix.preserveWordSuffix([LayoutReplayStroke(keys.last!, text: "👩🏽‍💻")])
    _ = suffix.release(now: 1)
    suffix.append(LayoutReplayStroke(LayoutStroke(49)))
    suffix.append(LayoutReplayStroke(LayoutStroke(36)))
    let suffixMessage = suffix.shapeMessage(kind: .layout, table: table, target: .english, context: context)
    messages.append(suffixMessage)
    check(suffixMessage.contains("resultChars=3 boundary=punct released=true tailKeys=2 tailBoundaries=2"))
    var actualSuffix = LayoutReplayCounts()
    check(suffix.perform(table: table, target: .english, select: { true }, send: { actualSuffix.posted(code: $0.stroke.code, text: $0.text); return true }))
    expectEqual(suffix.plannedCounts(table: table, target: .english), actualSuffix)
    expectEqual(actualSuffix.deletions, 6)
    expectEqual(actualSuffix.characters, 6)
    var compacted: [String] = []
    var long = LayoutTypingState(report: { _ in }, reportBackspace: { compacted.append($0.message) })
    for _ in 0..<1025 { long.keyDown(0, flags: [], table: table, language: .english) }
    check(compacted.isEmpty)
    long.keyDown(51, flags: [], table: table, language: .english)
    expectEqual(compacted, ["backspace: deleted=letter wordBefore=0 wordAfter=0 context=letter blockPrefix=true contextLimit=true"])
    messages += compacted
    for message in messages {
        check(!message.contains(secret))
        check((secret + "фывприветб").allSatisfy { !message.contains($0) }, "shape log must not contain input letters")
        check(!message.contains("code="))
    }
}
