#if os(macOS)
import Foundation
import Synchronization

/// Keep nested typesetting off the small cooperative worker stacks. The
/// actual actor job runs here, preserving task-local deadlines and cancellation.
/// Each session keeps one worker only while there is work to drain.
final class ReaderSessionExecutor: SerialExecutor {
    // nil means idle. An empty queue with a worker is distinct from idle:
    // a job may enqueue another job before the current batch completes.
    private let pending = Mutex<[UnownedJob]?>(nil)

    func enqueue(_ job: consuming ExecutorJob) {
        let queued = UnownedJob(job)
        let start = pending.withLock { queue in
            if queue == nil {
                queue = [queued]
                return true
            }
            queue?.append(queued)
            return false
        }
        guard start else { return }
        let worker = Thread { [self] in drain() }
        worker.name = "Baren Reader"
        worker.qualityOfService = .userInitiated
        worker.stackSize = 32 * 1_048_576
        worker.start()
    }

    private func drain() {
        while true {
            let batch = pending.withLock { queue -> [UnownedJob] in
                let batch = queue ?? []
                queue = batch.isEmpty ? nil : []
                return batch
            }
            if batch.isEmpty { return }
            for job in batch {
                autoreleasepool { job.runSynchronously(on: asUnownedSerialExecutor()) }
            }
        }
    }
}
#endif
