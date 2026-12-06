import Foundation

/// Own one coordinator per open document on the UI actor. The operation performs
/// its work on an actor such as ReaderDocumentSession; this class only publishes
/// the latest request. A cancelled backend is allowed to finish without replacing
/// the visible result. Closing the document is terminal.
@MainActor
public final class ReaderRenderCoordinator<Request: Sendable, Output: Sendable> {
    public enum Phase: String, Sendable { case idle, running, ready, failed, closed }

    public struct State: Sendable {
        public let phase: Phase
        public let requestID: UUID?
        public let displayed: Output?
        public let errorDescription: String?
    }

    public enum CoordinatorError: Error { case closed }

    public private(set) var state: State = .init(
        phase: .idle, requestID: nil, displayed: nil, errorDescription: nil)
    public var onChange: (@MainActor (State) -> Void)?
    private let operation: @Sendable (Request) async throws -> Output
    private var task: Task<Void, Never>?

    public init(operation: @escaping @Sendable (Request) async throws -> Output) {
        self.operation = operation
    }

    deinit { task?.cancel() }

    /// Preserve the last good preview during a new compilation or a current
    /// failure. Return an identity for logs; source/layout equality is not a job ID.
    @discardableResult
    public func submit(_ request: Request) throws -> UUID {
        guard state.phase != .closed else { throw CoordinatorError.closed }
        task?.cancel()
        let id = UUID()
        state = .init(phase: .running, requestID: id, displayed: state.displayed, errorDescription: nil)
        let operation = operation
        task = Task { [weak self] in
            do {
                try Task.checkCancellation()
                let result = try await operation(request)
                try Task.checkCancellation()
                self?.complete(result, id: id)
            } catch is CancellationError {
                self?.cancelled(id: id)
            } catch {
                // A backend can throw its own error after cancellation. It is
                // still obsolete and must not replace the newer job's state.
                guard !Task.isCancelled else { self?.cancelled(id: id); return }
                self?.failed(error, id: id)
            }
        }
        // Install the task before notifying the UI. A callback can synchronously
        // submit another setting or close the document; it must cancel this task.
        onChange?(state)
        return id
    }

    public func cancel() {
        guard state.phase != .closed else { return }
        guard task != nil || state.requestID != nil || state.errorDescription != nil else { return }
        task?.cancel()
        task = nil
        publish(.init(phase: state.displayed == nil ? .idle : .ready,
                      requestID: nil, displayed: state.displayed, errorDescription: nil))
    }

    public func close() {
        guard state.phase != .closed else { return }
        task?.cancel()
        task = nil
        publish(.init(phase: .closed, requestID: nil, displayed: nil, errorDescription: nil))
        onChange = nil
    }

    /// Used by the host when an action must await the current render. This does
    /// not await a superseded task; cancelled work may be completing independently.
    public func waitForCurrentRequest() async { await task?.value }

    private func complete(_ result: Output, id: UUID) {
        guard state.phase == .running, state.requestID == id else { return }
        task = nil
        publish(.init(phase: .ready, requestID: id, displayed: result, errorDescription: nil))
    }

    private func cancelled(id: UUID) {
        guard state.phase == .running, state.requestID == id else { return }
        task = nil
        publish(.init(phase: state.displayed == nil ? .idle : .ready,
                      requestID: nil, displayed: state.displayed, errorDescription: nil))
    }

    private func failed(_ error: any Error, id: UUID) {
        guard state.phase == .running, state.requestID == id else { return }
        task = nil
        publish(.init(phase: .failed, requestID: id, displayed: state.displayed,
                      errorDescription: String(describing: error)))
    }

    private func publish(_ next: State) {
        state = next
        onChange?(next)
    }
}
