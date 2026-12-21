import Foundation

public enum LayoutHeldInputDelivery {
    @discardableResult public static func deliver<Event, Correction>(_ event: Event, state: inout LayoutTypingState, correction: inout Correction?, send: (Event) -> Bool, report: (LayoutLogEvent) -> Void = LayoutDiagnostics.emit) -> Bool {
        guard send(event) else {
            reject(state: &state, correction: &correction, report: report)
            return false
        }
        return true
    }
    public static func reject<Correction>(state: inout LayoutTypingState, correction: inout Correction?, report: (LayoutLogEvent) -> Void = LayoutDiagnostics.emit) {
        correction = nil
        state.reset(reason: .replayRejected)
        report(.heldDeliveryRefused)
    }
}
