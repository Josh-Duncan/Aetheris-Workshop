import Foundation

/// A fixed-capacity, overwrite-oldest ring buffer for timestamped samples.
///
/// The buffer stores up to `capacity` samples. When full, the oldest sample
/// is evicted to make room for the new one. The insertion position wraps
/// deterministically around the fixed-size storage array.
///
/// This is the core bounded-memory primitive used by all metric history
/// stores. It does not perform time-based pruning on its own — that is
/// handled by the caller so that capacity and retention constraints can
/// be reasoned about separately.
final class RingBuffer<T> {
    private var storage: [T?]
    private var count = 0
    private var insertIndex = 0

    /// The configured maximum number of samples the buffer will hold.
    let capacity: Int

    /// Whether the buffer has reached its capacity.
    var isFull: Bool { count == capacity }

    /// The current number of stored samples.
    var size: Int { count }

    /// Creates a ring buffer with the given capacity.
    ///
    /// - Parameter capacity: Maximum number of samples. Must be positive.
    init(capacity: Int) {
        precondition(capacity > 0, "Ring buffer capacity must be positive")
        self.capacity = capacity
        self.storage = Array(repeating: nil, count: capacity)
    }

    /// Inserts a sample into the buffer.
    ///
    /// If the buffer is not full, the sample is appended. If the buffer is
    /// full, the oldest sample is evicted and the new sample is written in
    /// its place. The insertion order is always chronological with respect
    /// to the samples that remain in the buffer.
    ///
    /// - Parameter sample: The sample to insert.
    func insert(_ sample: T) {
        storage[insertIndex] = sample
        insertIndex = (insertIndex + 1) % capacity
        if count < capacity {
            count += 1
        }
    }

    /// Returns all samples in chronological order (oldest first).
    ///
    /// - Returns: A new array containing all samples from oldest to newest.
    func snapshot() -> [T] {
        var result: [T] = []
        result.reserveCapacity(count)
        for i in 0..<count {
            let index = (insertIndex - count + i + capacity) % capacity
            result.append(storage[index]!)
        }
        return result
    }

    /// Removes all samples whose wall-clock time is older than the given
    /// cutoff. Returns the number of samples removed.
    ///
    /// This is a best-effort pruning pass. It does not compact the buffer;
    /// removed slots remain reserved until overwritten by new insertions.
    /// The buffer's capacity-based eviction is independent of this method.
    ///
    /// - Parameter cutoff: Wall-clock time after which samples are retained.
    /// - Returns: The number of samples removed.
    @discardableResult
    func pruneOlderThan(_ cutoff: Date) -> Int {
        guard count > 0 else { return 0 }
        let before = count
        let pruned = storage.compactMap { sample -> T? in
            if let sample = sample {
                let sampleTime = wallTime(of: sample)
                return sampleTime >= cutoff ? sample : nil
            }
            return nil
        }
        storage = pruned
        count = storage.count
        // Rewrite the storage array to be contiguous after pruning.
        // Rebuild as a clean ring buffer state.
        let prunedCount = count
        var newStorage = Array(repeating: Optional<T>.none, count: capacity)
        for i in 0..<prunedCount {
            newStorage[i] = storage[i]
        }
        storage = newStorage
        insertIndex = prunedCount % capacity
        return before - count
    }

    // MARK: - Subscript

    /// Accesses the sample at the given chronological index.
    ///
    /// - Parameter index: The chronological position (0 = oldest).
    subscript(index: Int) -> T {
        precondition(index >= 0 && index < count, "Index out of bounds")
        let bufferIndex = (insertIndex - count + index + capacity) % capacity
        return storage[bufferIndex]!
    }

    // MARK: - Helper

    /// Extracts the wall-clock timestamp from a sample.
    ///
    /// Conforms to this protocol to enable time-based pruning.
    private func wallTime(of sample: T) -> Date {
        if let s = sample as? HistorySampleProtocol {
            return s.historyWallTime
        }
        // Fallback: this should never be reached because all supported
        // sample types conform to HistorySampleProtocol.
        return Date.distantPast
    }
}

// MARK: - HistorySampleProtocol

/// Protocol that all history sample types must conform to in order to
/// participate in time-based pruning.
protocol HistorySampleProtocol: Sendable {
    /// The wall-clock timestamp when the sample was captured.
    var historyWallTime: Date { get }
}

// MARK: - Monotonic time helper

/// Returns the current monotonic time in nanoseconds using Mach absolute time.
///
/// Converts Mach ticks to nanoseconds using `mach_timebase_info`.
/// This is the same approach used by existing providers (DiskProvider,
/// NetworkProvider) for elapsed-time calculations.
func monotonicNowNanoseconds() -> UInt64 {
    var timebase = mach_timebase_info_data_t()
    mach_timebase_info(&timebase)
    let ticks = mach_absolute_time()
    return ticks * UInt64(timebase.numer) / UInt64(timebase.denom)
}
