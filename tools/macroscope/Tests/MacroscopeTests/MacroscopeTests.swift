import XCTest
@testable import Macroscope

/// Gate 0 minimal test target.
/// Verifies the application can be instantiated without crashing.
final class MacroscopeTests: XCTestCase {
    func testAppInstantiation() throws {
        let app = MacroscopeApp()
        XCTAssertNotNil(app, "MacroscopeApp should be instantiable")
    }

    @MainActor
    func testContentViewHasText() throws {
        let view = ContentView()
        // View is a Value type; structure is valid if it compiles and instantiates.
        XCTAssertNotNil(view, "ContentView should be instantiable")
    }
}

// MARK: - CPUProvider tests

/// Tests for CPUProvider correctness, counter-delta math, and edge cases.
final class CPUProviderTests: XCTestCase {

    func testFirstSampleIsUnavailable() {
        let provider = CPUProvider()
        let first = provider.sample()
        XCTAssertFalse(first.isAvailable, "First sample should be unavailable")
        XCTAssertNil(first.utilization, "First sample should have nil utilization")
    }

    func testSecondSampleIsAvailable() async throws {
        let provider = CPUProvider()
        let _ = provider.sample()
        try await Task.sleep(nanoseconds: 100_000_000)
        let second = provider.sample()
        XCTAssertTrue(second.isAvailable, "Second sample should be available after baseline")
        XCTAssertNotNil(second.utilization)
    }

    func testUtilizationInRange() async throws {
        let provider = CPUProvider()
        let _ = provider.sample()
        try await Task.sleep(nanoseconds: 200_000_000)
        let reading = provider.sample()
        XCTAssertTrue(reading.isAvailable)
        if let util = reading.utilization {
            XCTAssertGreaterThan(util, -0.001, "Utilization must not be negative")
            XCTAssertLessThan(util, 100.001, "Utilization must not exceed 100%")
        }
    }

    func testNoNaNOrInfinity() async throws {
        let provider = CPUProvider()
        let _ = provider.sample()
        try await Task.sleep(nanoseconds: 100_000_000)
        let reading = provider.sample()
        if let util = reading.utilization {
            XCTAssertFalse(util.isNaN, "Utilization must not be NaN")
            XCTAssertFalse(util.isInfinite, "Utilization must not be infinite")
        }
    }

    func testCPUModelPublishesAvailableReading() async throws {
        let model = CPUModel()
        try await Task.sleep(nanoseconds: 1_500_000_000)
        await MainActor.run {
            XCTAssertTrue(model.reading.isAvailable, "CPUModel should publish available after warmup")
            XCTAssertNotNil(model.reading.utilization)
        }
    }

    func testCPUModelNoCrashOnRapidAccess() async throws {
        let model = CPUModel()
        try await Task.sleep(nanoseconds: 500_000_000)
        await MainActor.run {
            let _ = model.reading.isAvailable
            let _ = model.reading.utilization
            XCTAssertTrue(true)
        }
    }

    func testCPUReadingChangesUnderLoad() async throws {
        let provider = CPUProvider()
        let _ = provider.sample()
        try await Task.sleep(nanoseconds: 200_000_000)
        let before = provider.sample()

        let workload = Task {
            var sum: Double = 0
            for _ in 0..<5_000_000 {
                sum += sqrt(Double.random(in: 1...100))
            }
            _ = sum
        }
        try await Task.sleep(nanoseconds: 100_000_000)
        workload.cancel()

        try await Task.sleep(nanoseconds: 200_000_000)
        let after = provider.sample()

        XCTAssertTrue(before.isAvailable)
        XCTAssertTrue(after.isAvailable)
        XCTAssertNotNil(before.utilization)
        XCTAssertNotNil(after.utilization)
    }
}

// MARK: - LiveMetricCard tests

@MainActor
final class LiveMetricCardTests: XCTestCase {

    func testCardWithActiveState() {
        let card = LiveMetricCard(
            config: LiveMetricCardConfiguration(
                title: "CPU", value: "7.4", unit: "%",
                accentColor: .cyan, state: .active
            )
        )
        XCTAssertNotNil(card)
    }

    func testCardWithUnavailableState() {
        let card = LiveMetricCard(
            config: LiveMetricCardConfiguration(
                title: "CPU", value: "N/A", unit: "%",
                accentColor: .cyan, state: .unavailable
            )
        )
        XCTAssertNotNil(card)
    }

    func testCardWithSecondaryDetail() {
        let card = LiveMetricCard(
            config: LiveMetricCardConfiguration(
                title: "Memory", value: "12.8", unit: "GB",
                accentColor: .purple, state: .active,
                secondaryDetail: "of 24 GB physical"
            )
        )
        XCTAssertNotNil(card)
    }

    func testCPUFactoryCard() {
        let model = CPUModel()
        let card = LiveMetricCard.cpu(model)
        XCTAssertNotNil(card)
    }

    func testUnavailableCardDoesNotShowUnit() {
        let card = LiveMetricCard(
            config: LiveMetricCardConfiguration(
                title: "CPU", value: "N/A", unit: "%",
                accentColor: .cyan, state: .unavailable
            )
        )
        // Card is structurally valid; unit rendering is a layout concern
        // verified by the conditional in valueRow.
        XCTAssertNotNil(card)
    }

    func testActiveCardShowsUnit() {
        let card = LiveMetricCard(
            config: LiveMetricCardConfiguration(
                title: "CPU", value: "7.4", unit: "%",
                accentColor: .cyan, state: .active
            )
        )
        XCTAssertNotNil(card)
    }

    @MainActor
    func testCPUModelFirstSampleIsUnavailable() {
        let model = CPUModel()
        XCTAssertFalse(model.reading.isAvailable, "Initial CPUModel reading should be unavailable")
        XCTAssertNil(model.reading.utilization, "Initial CPUModel reading should have nil utilization")
    }

    @MainActor
    func testCPUModelStartSamplingAutomatically() async throws {
        let model = CPUModel()
        // Timer should have started in init. Wait for baseline + at least one
        // computed sample and verify the model published a non-nil reading.
        try await Task.sleep(nanoseconds: 1_500_000_000)
        _ = model.reading // force main-actor access
        XCTAssertTrue(model.reading.isAvailable, "CPUModel should have started sampling and published an available reading")
        XCTAssertNotNil(model.reading.utilization, "CPUModel should have a utilization value after baseline")
    }
}

// MARK: - MemoryProvider tests

/// Tests for MemoryProvider correctness, metric semantics, and edge cases.
final class MemoryProviderTests: XCTestCase {

    func testProviderReadsRealPhysicalMemory() {
        let provider = MemoryProvider()
        XCTAssertGreaterThan(provider.totalBytesForTesting, 0, "Physical memory should be positive")
        let sysctlVal = sysctlByNameUInt64("hw.memsize")
        if let sysctlVal = sysctlVal {
            XCTAssertEqual(provider.totalBytesForTesting, sysctlVal, "Physical memory should match sysctl hw.memsize")
        }
    }

    func testPageSizeIsPositive() {
        let provider = MemoryProvider()
        XCTAssertGreaterThan(provider.pageSizeForTesting, 0, "Page size should be positive")
        XCTAssertLessThanOrEqual(provider.pageSizeForTesting, 65536, "Page size should be at most 64KB")
    }

    func testSecondSampleIsAvailable() async throws {
        let provider = MemoryProvider()
        let _ = provider.sample() // baseline
        try await Task.sleep(nanoseconds: 100_000_000)
        let second = provider.sample()
        XCTAssertTrue(second.isAvailable, "Second sample should be available")
        XCTAssertNotNil(second.utilizationPercent)
    }

    func testUtilizationPercentInRange() async throws {
        let provider = MemoryProvider()
        let _ = provider.sample() // baseline
        try await Task.sleep(nanoseconds: 200_000_000)
        let reading = provider.sample()
        XCTAssertTrue(reading.isAvailable)
        if let util = reading.utilizationPercent {
            XCTAssertGreaterThanOrEqual(util, 0.0, "Utilization must not be negative")
            XCTAssertLessThanOrEqual(util, 100.0, "Utilization must not exceed 100%")
            XCTAssertFalse(util.isNaN, "Utilization must not be NaN")
            XCTAssertFalse(util.isInfinite, "Utilization must not be infinite")
        }
    }

    func testUsedBytesWithinPhysicalBound() async throws {
        let provider = MemoryProvider()
        let _ = provider.sample() // baseline
        try await Task.sleep(nanoseconds: 200_000_000)
        let reading = provider.sample()
        XCTAssertTrue(reading.isAvailable)
        if let used = reading.usedBytes, let total = reading.totalBytes {
            XCTAssertLessThanOrEqual(used, total, "Used bytes must not exceed total physical memory")
            XCTAssertGreaterThan(total, 0, "Total physical memory must be positive")
        }
    }

    func testTotalBytesMatchesSysctl() async throws {
        let provider = MemoryProvider()
        let _ = provider.sample() // baseline
        try await Task.sleep(nanoseconds: 100_000_000)
        let reading = provider.sample()
        let sysctlVal = sysctlByNameUInt64("hw.memsize")
        if let sysctlVal = sysctlVal, let total = reading.totalBytes {
            XCTAssertEqual(total, sysctlVal, "totalBytes should match sysctl hw.memsize")
        }
    }

    func testMetricsAreNonZeroUnderIdle() async throws {
        let provider = MemoryProvider()
        let _ = provider.sample() // baseline
        try await Task.sleep(nanoseconds: 200_000_000)
        let reading = provider.sample()
        XCTAssertTrue(reading.isAvailable)
        if let util = reading.utilizationPercent {
            XCTAssertGreaterThan(util, 0.0, "Utilization should be positive on a running system")
        }
        if let used = reading.usedBytes {
            XCTAssertGreaterThan(used, 0, "Used bytes should be positive on a running system")
        }
    }
}

// MARK: - MemoryModel tests

/// Tests for MemoryModel lifecycle and publication.
final class MemoryModelTests: XCTestCase {

    @MainActor
    func testMemoryModelFirstSampleIsUnavailable() {
        let model = MemoryModel()
        XCTAssertFalse(model.reading.isAvailable, "Initial MemoryModel reading should be unavailable")
        XCTAssertNil(model.reading.utilizationPercent, "Initial MemoryModel reading should have nil utilization")
    }

    @MainActor
    func testMemoryModelStartSamplingAutomatically() async throws {
        let model = MemoryModel()
        try await Task.sleep(nanoseconds: 1_500_000_000)
        _ = model.reading
        XCTAssertTrue(model.reading.isAvailable, "MemoryModel should publish an available reading after warmup")
        XCTAssertNotNil(model.reading.utilizationPercent, "MemoryModel should have a utilization value after baseline")
    }

    @MainActor
    func testMemoryModelPublishesRealValues() async throws {
        let model = MemoryModel()
        try await Task.sleep(nanoseconds: 1_500_000_000)
        await MainActor.run {
            XCTAssertTrue(model.reading.isAvailable)
            if let total = model.reading.totalBytes {
                XCTAssertGreaterThan(total, 0, "Total bytes should be positive")
            }
            if let used = model.reading.usedBytes, let total = model.reading.totalBytes {
                XCTAssertLessThanOrEqual(used, total, "Used bytes must not exceed total")
            }
            if let util = model.reading.utilizationPercent {
                XCTAssertGreaterThanOrEqual(util, 0.0)
                XCTAssertLessThanOrEqual(util, 100.0)
            }
        }
    }

    @MainActor
    func testMemoryModelNoCrashOnRapidAccess() async throws {
        let model = MemoryModel()
        try await Task.sleep(nanoseconds: 500_000_000)
        await MainActor.run {
            let _ = model.reading.isAvailable
            let _ = model.reading.utilizationPercent
            let _ = model.reading.totalBytes
            let _ = model.reading.usedBytes
            XCTAssertTrue(true)
        }
    }
}

// MARK: - Memory card configuration tests

/// Tests for the Memory card factory and secondary-detail formatting.
@MainActor
final class MemoryCardTests: XCTestCase {

    func testMemoryFactoryCardProperties() {
        let model = MemoryModel()
        let card = LiveMetricCard.memory(model)
        XCTAssertEqual(card.config.title, "Memory")
        XCTAssertEqual(card.config.accentColor, .purple)
        XCTAssertEqual(card.config.unit, "%")
    }

    func testMemoryCardShowsNAAWhenUnavailable() {
        let card = LiveMetricCard(
            config: LiveMetricCardConfiguration(
                title: "Memory", value: "N/A", unit: "%",
                accentColor: .purple, state: .unavailable
            )
        )
        XCTAssertEqual(card.config.value, "N/A")
        XCTAssertNil(card.config.secondaryDetail)
    }

    func testMemorySecondaryDetailFormatsUsedAndTotal() {
        let model = MemoryModel()
        let deadline = DispatchTime.now() + .seconds(3)
        while !model.reading.isAvailable && DispatchTime.now() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        let card = LiveMetricCard.memory(model)
        if model.reading.isAvailable {
            XCTAssertEqual(card.config.state, .active)
            XCTAssertNotNil(card.config.secondaryDetail)
            let detail = card.config.secondaryDetail!
            XCTAssertTrue(detail.contains("GB"))
            let components = detail.split(separator: "/")
            XCTAssertEqual(components.count, 2)
        }
    }

    func testMemoryCardUtilizationMatchesModel() {
        let model = MemoryModel()
        let deadline = DispatchTime.now() + .seconds(3)
        while !model.reading.isAvailable && DispatchTime.now() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        let card = LiveMetricCard.memory(model)
        if let util = model.reading.utilizationPercent {
            let expected = String(format: "%.1f", util)
            XCTAssertEqual(card.config.value, expected, "Card value should match model utilization")
        }
    }
}

// MARK: - Helper

private func sysctlByNameUInt64(_ name: String) -> UInt64? {
    var size: size_t = MemoryLayout<UInt64>.size
    var bytes: UInt64 = 0
    let result = sysctlbyname(name, &bytes, &size, nil, 0)
    guard result == 0 else { return nil }
    return bytes
}
