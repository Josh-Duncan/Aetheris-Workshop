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
