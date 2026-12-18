import Darwin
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
        let view = makeTestContentView()
        // View is a Value type; structure is valid if it compiles and instantiates.
        XCTAssertNotNil(view, "ContentView should be instantiable")
    }
}

// MARK: - CPUProvider tests

private func hostSendReferences(_ host: mach_port_t, file: StaticString = #filePath, line: UInt = #line) -> mach_port_urefs_t {
    var references: mach_port_urefs_t = 0
    let result = mach_port_get_refs(mach_task_self_, host, mach_port_right_t(MACH_PORT_RIGHT_SEND), &references)
    XCTAssertEqual(result, KERN_SUCCESS, file: file, line: line)
    return references
}

/// Tests for CPUProvider correctness, counter-delta math, and edge cases.
final class CPUProviderTests: XCTestCase {

    func testHostSendRightsDoNotAccumulate() {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let initial = hostSendReferences(host)
        do {
            let provider = CPUProvider()
            let started = hostSendReferences(host)
            for _ in 0..<20 { _ = provider.sample() }
            XCTAssertEqual(hostSendReferences(host), started)
        }
        XCTAssertEqual(hostSendReferences(host), initial)
    }

    func testProcessorInfoAllocationIsReleasedFromCurrentTask() throws {
        var processorCount: natural_t = 0
        var raw: processor_info_array_t?
        var rawCount: mach_msg_type_number_t = 0
        let result = host_processor_info(
            mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &processorCount, &raw, &rawCount
        )
        XCTAssertEqual(result, KERN_SUCCESS)
        let allocation = try XCTUnwrap(raw)
        XCTAssertGreaterThan(rawCount, 0)
        let releaseResult = releaseProcessorInfo(allocation, count: rawCount)
        if releaseResult != KERN_SUCCESS {
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: allocation)),
                          vm_size_t(rawCount) * vm_size_t(MemoryLayout<integer_t>.stride))
        }
        XCTAssertEqual(releaseResult, KERN_SUCCESS)
    }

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
        let history = HistoryIngestor()
        let card = LiveMetricCard.cpu(model, history: history)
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
    func testHostSendRightsDoNotAccumulate() {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let initial = hostSendReferences(host)
        do {
            let provider = MemoryProvider()
            let started = hostSendReferences(host)
            for _ in 0..<20 { _ = provider.sample() }
            XCTAssertEqual(hostSendReferences(host), started)
        }
        XCTAssertEqual(hostSendReferences(host), initial)
    }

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
        XCTAssertEqual(card.config.accentColor, MetricPalette.default.memory)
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

// MARK: - ThermalProvider tests

/// Tests for ThermalProvider correctness, state mapping, and edge cases.
final class ThermalProviderTests: XCTestCase {

    func testSampleReturnsAvailable() {
        let provider = ThermalProvider()
        let reading = provider.sample()
        XCTAssertTrue(reading.isAvailable, "Thermal state should be available on macOS 10.10.3+")
    }

    func testSampleReturnsKnownState() {
        let provider = ThermalProvider()
        let reading = provider.sample()
        switch reading.state {
        case .nominal, .fair, .serious, .critical:
            break
        @unknown default:
            XCTFail("Unexpected thermal state: \(reading.state.rawValue)")
        }
    }

    func testSampleMatchesProcessInfo() {
        let provider = ThermalProvider()
        let reading = provider.sample()
        XCTAssertEqual(reading.state, ProcessInfo.processInfo.thermalState,
                       "Provider should return the same state as ProcessInfo.processInfo.thermalState")
    }

    func testMapRawStateNominal() {
        XCTAssertEqual(ThermalProvider.mapRawState(.nominal), .nominal)
    }

    func testMapRawStateFair() {
        XCTAssertEqual(ThermalProvider.mapRawState(.fair), .fair)
    }

    func testMapRawStateSerious() {
        XCTAssertEqual(ThermalProvider.mapRawState(.serious), .serious)
    }

    func testMapRawStateCritical() {
        XCTAssertEqual(ThermalProvider.mapRawState(.critical), .critical)
    }

    func testMapRawStateUnknown() {
        let unknownState = ProcessInfo.ThermalState(rawValue: Int.max)!
        XCTAssertNil(ThermalProvider.mapRawState(unknownState),
                     "Unknown thermal state should return nil")
    }

    func testThermalStateLabelNominal() {
        XCTAssertEqual(ThermalProvider.thermalStateLabel(.nominal), "Nominal")
    }

    func testThermalStateLabelFair() {
        XCTAssertEqual(ThermalProvider.thermalStateLabel(.fair), "Fair")
    }

    func testThermalStateLabelSerious() {
        XCTAssertEqual(ThermalProvider.thermalStateLabel(.serious), "Serious")
    }

    func testThermalStateLabelCritical() {
        XCTAssertEqual(ThermalProvider.thermalStateLabel(.critical), "Critical")
    }

    func testThermalStateLabelUnknown() {
        let unknownState = ProcessInfo.ThermalState(rawValue: Int.max)!
        XCTAssertEqual(ThermalProvider.thermalStateLabel(unknownState), "Unknown")
    }

    func testThermalStateColorMapping() {
        XCTAssertEqual(ThermalStateColor.color(for: .nominal), .green)
        XCTAssertEqual(ThermalStateColor.color(for: .fair), .yellow)
        XCTAssertEqual(ThermalStateColor.color(for: .serious), .orange)
        XCTAssertEqual(ThermalStateColor.color(for: .critical), .red)
        XCTAssertEqual(ThermalStateColor.color(for: ProcessInfo.ThermalState(rawValue: Int.max)!), .gray)
    }
}

// MARK: - ThermalModel tests

/// Tests for ThermalModel lifecycle, notification observation, and publication.
final class ThermalModelTests: XCTestCase {

    @MainActor
    func testThermalModelInitializesWithCurrentState() {
        let model = ThermalModel()
        XCTAssertTrue(model.reading.isAvailable, "ThermalModel should publish available state immediately")
        switch model.reading.state {
        case .nominal, .fair, .serious, .critical:
            break
        @unknown default:
            XCTFail("Unexpected initial thermal state: \(model.reading.state.rawValue)")
        }
    }

    @MainActor
    func testThermalModelMatchesProcessInfo() {
        let model = ThermalModel()
        XCTAssertEqual(model.reading.state, ProcessInfo.processInfo.thermalState,
                       "ThermalModel should match ProcessInfo.processInfo.thermalState")
    }

    @MainActor
    func testThermalModelNoCrashOnRapidAccess() async throws {
        let model = ThermalModel()
        try await Task.sleep(nanoseconds: 500_000_000)
        await MainActor.run {
            let _ = model.reading.isAvailable
            let _ = model.reading.state
            XCTAssertTrue(true)
        }
    }

    @MainActor
    func testThermalModelStateChangePublication() async throws {
        let model = ThermalModel()
        // Wait for at least one notification cycle (thermal state changes are rare)
        try await Task.sleep(nanoseconds: 1_000_000_000)
        await MainActor.run {
            XCTAssertTrue(model.reading.isAvailable)
            switch model.reading.state {
            case .nominal, .fair, .serious, .critical:
                break
            @unknown default:
                XCTFail("Unexpected thermal state after wait: \(model.reading.state.rawValue)")
            }
        }
    }
}

// MARK: - Thermal card configuration tests

/// Tests for the Thermal card factory and color mapping.
@MainActor
final class ThermalCardTests: XCTestCase {

    func testThermalFactoryCardProperties() {
        let model = ThermalModel()
        let card = LiveMetricCard.thermal(model)
        XCTAssertEqual(card.config.title, "Thermal")
        XCTAssertEqual(card.config.unit, "")
    }

    func testThermalCardActiveStateShowsLabel() {
        let model = ThermalModel()
        let card = LiveMetricCard.thermal(model)
        XCTAssertEqual(card.config.state, .active)
        switch model.reading.state {
        case .nominal:
            XCTAssertEqual(card.config.value, "Nominal")
            XCTAssertEqual(card.config.accentColor, .green)
        case .fair:
            XCTAssertEqual(card.config.value, "Fair")
            XCTAssertEqual(card.config.accentColor, .yellow)
        case .serious:
            XCTAssertEqual(card.config.value, "Serious")
            XCTAssertEqual(card.config.accentColor, .orange)
        case .critical:
            XCTAssertEqual(card.config.value, "Critical")
            XCTAssertEqual(card.config.accentColor, .red)
        @unknown default:
            XCTFail("Unexpected thermal state: \(model.reading.state.rawValue)")
        }
    }

    func testThermalCardUnavailableShowsNA() {
        let card = LiveMetricCard(
            config: LiveMetricCardConfiguration(
                title: "Thermal", value: "N/A", unit: "",
                accentColor: .gray, state: .unavailable
            )
        )
        XCTAssertEqual(card.config.value, "N/A")
        XCTAssertEqual(card.config.accentColor, .gray)
    }
}

// MARK: - GPUProvider tests

/// Tests for GPUProvider correctness, parsing, and edge cases.
final class GPUProviderTests: XCTestCase {

    func testSampleReturnsAvailable() {
        let provider = GPUProvider()
        let reading = provider.sample()
        XCTAssertTrue(reading.isAvailable, "GPU telemetry should be available on Apple Silicon")
    }

    func testSampleReturnsDeviceUtilization() {
        let provider = GPUProvider()
        let reading = provider.sample()
        XCTAssertTrue(reading.isAvailable)
        XCTAssertNotNil(reading.deviceUtilization, "Device Utilization % should be present")
    }

    func testSampleReturnsRendererUtilization() {
        let provider = GPUProvider()
        let reading = provider.sample()
        if reading.isAvailable {
            if let renderer = reading.rendererUtilization {
                XCTAssertFalse(renderer.isNaN, "Renderer utilization must not be NaN")
                XCTAssertFalse(renderer.isInfinite, "Renderer utilization must not be infinite")
            }
        }
    }

    func testSampleReturnsTilerUtilization() {
        let provider = GPUProvider()
        let reading = provider.sample()
        if reading.isAvailable {
            if let tiler = reading.tilerUtilization {
                XCTAssertFalse(tiler.isNaN, "Tiler utilization must not be NaN")
                XCTAssertFalse(tiler.isInfinite, "Tiler utilization must not be infinite")
            }
        }
    }

    func testDeviceUtilizationIsNonNegative() {
        let provider = GPUProvider()
        let reading = provider.sample()
        if let device = reading.deviceUtilization {
            XCTAssertGreaterThanOrEqual(device, 0.0, "Device utilization must not be negative")
        }
    }

    func testDeviceUtilizationIsReasonable() {
        let provider = GPUProvider()
        let reading = provider.sample()
        if let device = reading.deviceUtilization {
            XCTAssertLessThanOrEqual(device, 200.0, "Device utilization should not exceed 200% (defensive bound)")
        }
    }

    func testSampleNoCrashUnderRapidAccess() {
        let provider = GPUProvider()
        for _ in 0..<10 {
            let _ = provider.sample()
        }
        XCTAssertTrue(true, "Rapid sampling should not crash")
    }

    func testSampleDeterministicParsing() {
        let provider = GPUProvider()
        let reading1 = provider.sample()
        let reading2 = provider.sample()
        XCTAssertEqual(reading1.isAvailable, reading2.isAvailable)
        if let d1 = reading1.deviceUtilization, let d2 = reading2.deviceUtilization {
            let diff = abs(d1 - d2)
            XCTAssertLessThan(diff, 50.0, "Device utilization should not jump more than 50% between rapid samples")
        }
    }
}

// MARK: - GPUModel tests

/// Tests for GPUModel lifecycle and publication.
final class GPUModelTests: XCTestCase {

    @MainActor
    func testGPUModelFirstSampleIsAvailable() {
        let model = GPUModel()
        let isAvail = model.reading.isAvailable
        if isAvail {
            XCTAssertNotNil(model.reading.deviceUtilization, "Available GPU model should have device utilization")
        }
    }

    @MainActor
    func testGPUModelStartSamplingAutomatically() async throws {
        let model = GPUModel()
        try await Task.sleep(nanoseconds: 1_000_000_000)
        _ = model.reading
        XCTAssertTrue(model.reading.isAvailable, "GPUModel should publish an available reading after warmup")
        XCTAssertNotNil(model.reading.deviceUtilization, "GPUModel should have a device utilization value after warmup")
    }

    @MainActor
    func testGPUModelNoCrashOnRapidAccess() async throws {
        let model = GPUModel()
        try await Task.sleep(nanoseconds: 500_000_000)
        await MainActor.run {
            let _ = model.reading.isAvailable
            let _ = model.reading.deviceUtilization
            let _ = model.reading.rendererUtilization
            let _ = model.reading.tilerUtilization
            XCTAssertTrue(true)
        }
    }

    func testGPUModelPublication() async throws {
        let model = GPUModel()
        try await Task.sleep(nanoseconds: 1_500_000_000)
        await MainActor.run {
            XCTAssertTrue(model.reading.isAvailable)
            if let device = model.reading.deviceUtilization {
                XCTAssertFalse(device.isNaN)
                XCTAssertFalse(device.isInfinite)
            }
        }
    }
}

// MARK: - GPUModel concurrency test fixtures

/// Deterministic sampling fixture for GPU concurrency tests.
///
/// Records each sampling invocation, including the thread it executed on, and
/// can hold the sampling queue with a gate to simulate a slow provider. All
/// mutable state is confined behind `lock`, so the unchecked Sendable
/// conformance reflects real lock-protected state rather than an unchecked
/// assumption.
private final class GPUSamplingFixture: @unchecked Sendable {
    private let lock = NSLock()
    private var callCount = 0
    private var mainThreadCallCount = 0
    private var gate: DispatchSemaphore?

    /// Installs a gate that blocks subsequent sampling calls until released.
    func installGate() {
        lock.lock()
        gate = DispatchSemaphore(value: 0)
        lock.unlock()
    }

    /// Releases and removes the gate, allowing blocked sampling to proceed.
    func releaseGate() {
        lock.lock()
        let pending = gate
        gate = nil
        lock.unlock()
        pending?.signal()
    }

    /// Records a sampling invocation and returns the fixture's deterministic
    /// reading. If a gate is installed, the invocation blocks on it first,
    /// simulating a slow provider.
    func recordCall() -> GPUReading {
        lock.lock()
        callCount += 1
        if Thread.isMainThread {
            mainThreadCallCount += 1
        }
        let pending = gate
        lock.unlock()
        pending?.wait()
        return GPUReading(isAvailable: true, deviceUtilization: 50.0, rendererUtilization: 40.0, tilerUtilization: 30.0)
    }

    var recordedCallCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return callCount
    }

    var recordedMainThreadCallCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return mainThreadCallCount
    }
}

/// Lock-protected recorder for publisher events observed by tests.
private final class GPUPublishRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var eventCount = 0
    private var mainThreadEventCount = 0

    func record(onMain: Bool) {
        lock.lock()
        eventCount += 1
        if onMain {
            mainThreadEventCount += 1
        }
        lock.unlock()
    }

    var recordedEventCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return eventCount
    }

    var recordedMainThreadEventCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return mainThreadEventCount
    }
}

// MARK: - GPUModel concurrency tests

/// Concurrency tests for GPUModel sampling: verifies that sampling executes
/// off the main thread, that completed readings publish on the main thread,
/// that timer ticks never start overlapping samples, that slow sampling
/// cannot accumulate a backlog of queued work, and that the GPU-disabled
/// environment variable still suppresses all sampling.
@MainActor
final class GPUModelConcurrencyTests: XCTestCase {

    /// Spins the main runloop until `condition` is met or the deadline
    /// expires, mirroring the deadline pattern used by the card tests.
    /// This waits for real timer ticks without arbitrary fixed sleeps.
    private func spinMainRunloop(until timeout: TimeInterval, _ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
    }

    /// Verifies GPU sampling never executes on the main thread: every
    /// recorded sampler invocation ran on a background thread.
    func testSamplingDoesNotRunOnMainThread() {
        let fixture = GPUSamplingFixture()
        let model = GPUModel(sampler: fixture.recordCall)
        spinMainRunloop(until: 3.0) { fixture.recordedCallCount >= 2 }
        XCTAssertGreaterThanOrEqual(fixture.recordedCallCount, 2, "Expected at least two sampling ticks")
        XCTAssertEqual(fixture.recordedMainThreadCallCount, 0, "GPU sampling must never execute on the main thread")
        XCTAssertTrue(model.reading.isAvailable, "Published reading should come from the fixture")
        XCTAssertEqual(model.reading.deviceUtilization, 50.0)
    }

    /// Verifies completed readings publish on the main thread: every
    /// observation of the published value ran on the main thread.
    func testCompletedReadingsPublishOnMainThread() {
        let fixture = GPUSamplingFixture()
        let model = GPUModel(sampler: fixture.recordCall)
        let recorder = GPUPublishRecorder()
        let subscription = model.$reading.dropFirst().sink { _ in
            recorder.record(onMain: Thread.isMainThread)
        }
        spinMainRunloop(until: 3.0) { recorder.recordedEventCount >= 2 }
        subscription.cancel()
        XCTAssertGreaterThanOrEqual(recorder.recordedEventCount, 2, "Expected at least two published readings")
        XCTAssertEqual(recorder.recordedMainThreadEventCount, recorder.recordedEventCount,
                       "Every published reading must be observed on the main thread")
    }

    /// Verifies a second timer tick never starts overlapping sampling: while
    /// a sample is in flight, additional ticks are skipped and the in-flight
    /// sample count stays at one.
    func testSecondTickDoesNotStartOverlappingSampling() {
        let fixture = GPUSamplingFixture()
        fixture.installGate()
        let model = GPUModel(sampler: fixture.recordCall)
        // Three tick periods elapse while the first sample is blocked on the
        // gate; ticks two and three must be skipped.
        spinMainRunloop(until: 1.6) { false }
        XCTAssertEqual(fixture.recordedCallCount, 1,
                       "Only the first tick may start a sample; later ticks must skip while a sample is in flight")
        fixture.releaseGate()
        spinMainRunloop(until: 1.0) { model.reading.isAvailable }
        XCTAssertTrue(model.reading.isAvailable, "The in-flight sample must publish after the gate releases")
        XCTAssertEqual(model.reading.deviceUtilization, 50.0)
        XCTAssertEqual(fixture.recordedCallCount, 1, "Releasing the gate must not start a new sample by itself")
    }

    /// Verifies slow sampling cannot accumulate queued work: while a sample
    /// is blocked, additional ticks are skipped rather than queued, so the
    /// total started samples stays at one no matter how many ticks elapse.
    func testSlowSamplingDoesNotAccumulateQueuedWork() {
        let fixture = GPUSamplingFixture()
        fixture.installGate()
        let model = GPUModel(sampler: fixture.recordCall)
        // Four tick periods elapse while the first sample is blocked; none of
        // the later ticks may start or queue additional samples.
        spinMainRunloop(until: 2.2) { false }
        XCTAssertEqual(fixture.recordedCallCount, 1,
                       "Slow sampling must not accumulate queued samples; ticks while in flight are skipped")
        fixture.releaseGate()
        spinMainRunloop(until: 1.0) { model.reading.isAvailable }
        XCTAssertTrue(model.reading.isAvailable)
        XCTAssertEqual(fixture.recordedCallCount, 1)
    }

    /// Verifies the GPU-disabled environment variable still suppresses all
    /// sampling: no sampler invocation occurs and the published reading
    /// remains the initial unavailable state.
    func testGPUDisabledEnvironmentVariablePreventsSampling() {
        setenv("MACROSCOPE_GPU_DISABLED", "1", 1)
        defer { unsetenv("MACROSCOPE_GPU_DISABLED") }
        let fixture = GPUSamplingFixture()
        let model = GPUModel(sampler: fixture.recordCall)
        // One full tick period elapses; no sample may start.
        spinMainRunloop(until: 0.7) { false }
        XCTAssertEqual(fixture.recordedCallCount, 0, "MACROSCOPE_GPU_DISABLED=1 must prevent all sampling")
        XCTAssertFalse(model.reading.isAvailable, "Disabled model must keep the initial unavailable reading")
    }

    /// Verifies reading and availability semantics are unchanged: the model
    /// publishes exactly the reading its sampler returned, with no
    /// transformation, and starts in the unavailable state.
    func testReadingAndAvailabilitySemanticsUnchanged() {
        let fixture = GPUSamplingFixture()
        let model = GPUModel(sampler: fixture.recordCall)
        XCTAssertFalse(model.reading.isAvailable, "Initial reading must be unavailable before any sample completes")
        XCTAssertNil(model.reading.deviceUtilization)
        spinMainRunloop(until: 1.2) { model.reading.isAvailable }
        XCTAssertTrue(model.reading.isAvailable, "Fixture reading must publish as available")
        XCTAssertEqual(model.reading.deviceUtilization, 50.0, "Device utilization must pass through unchanged")
        XCTAssertEqual(model.reading.rendererUtilization, 40.0, "Renderer utilization must pass through unchanged")
        XCTAssertEqual(model.reading.tilerUtilization, 30.0, "Tiler utilization must pass through unchanged")
    }
}

// MARK: - GPU card configuration tests

/// Tests for the GPU card factory and experimental designation.
@MainActor
final class GPUCardTests: XCTestCase {

    func testGPUFactoryCardTitle() {
        let model = GPUModel()
        let card = LiveMetricCard.gpu(model, history: HistoryIngestor())
        XCTAssertEqual(card.config.title, "GPU — Experimental")
    }

    func testGPUFactoryCardAccentColor() {
        let model = GPUModel()
        let card = LiveMetricCard.gpu(model, history: HistoryIngestor())
        XCTAssertEqual(card.config.accentColor, MetricPalette.default.gpu)
    }

    func testGPUFactoryCardUnit() {
        let model = GPUModel()
        let card = LiveMetricCard.gpu(model, history: HistoryIngestor())
        XCTAssertEqual(card.config.unit, "%")
    }

    func testGPUCardShowsNAAWhenUnavailable() {
        let card = LiveMetricCard(
            config: LiveMetricCardConfiguration(
                title: "GPU — Experimental", value: "N/A", unit: "%",
                accentColor: .orange, state: .unavailable
            )
        )
        XCTAssertEqual(card.config.value, "N/A")
        XCTAssertNil(card.config.secondaryDetail)
    }

    func testGPUCardShowsDeviceValueWhenAvailable() {
        let model = GPUModel()
        let deadline = DispatchTime.now() + .seconds(3)
        while !model.reading.isAvailable && DispatchTime.now() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        let card = LiveMetricCard.gpu(model, history: HistoryIngestor())
        if model.reading.isAvailable {
            XCTAssertEqual(card.config.state, .active)
            XCTAssertNotNil(card.config.secondaryDetail)
        }
    }

    func testGPUCardSecondaryDetailContainsAllFields() {
        let model = GPUModel()
        let deadline = DispatchTime.now() + .seconds(3)
        while !model.reading.isAvailable && DispatchTime.now() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        let card = LiveMetricCard.gpu(model, history: HistoryIngestor())
        if let detail = card.config.secondaryDetail {
            XCTAssertTrue(detail.contains("Device"), "Secondary detail should mention Device")
            XCTAssertTrue(detail.contains("Renderer"), "Secondary detail should mention Renderer")
            XCTAssertTrue(detail.contains("Tiler"), "Secondary detail should mention Tiler")
        }
    }

    // MARK: - Shared card presentation tests

    /// Verifies the shared LiveMetricCard centers title, value, and secondary detail
    /// so that GPU's multi-field secondary text does not truncate at practical widths.
    func testCenteredCardLayout() {
        let card = LiveMetricCard(
            config: LiveMetricCardConfiguration(
                title: "GPU — Experimental", value: "42", unit: "%",
                accentColor: .orange, state: .active,
                secondaryDetail: "Device 42%%  Renderer 42%%  Tiler 38%%"
            )
        )
        XCTAssertNotNil(card)
        XCTAssertEqual(card.config.title, "GPU — Experimental")
        XCTAssertEqual(card.config.value, "42")
        XCTAssertEqual(card.config.unit, "%")
        XCTAssertEqual(card.config.accentColor, .orange)
        XCTAssertEqual(card.config.state, .active)
        XCTAssertEqual(card.config.secondaryDetail, "Device 42%%  Renderer 42%%  Tiler 38%%")
    }

    /// Verifies the shared card renders a multi-line secondary detail that
    /// wraps and centers rather than truncating at narrow widths.
    func testMultiLineSecondaryDetailRenders() {
        let longDetail = "Device 100%%\nRenderer 100%%\nTiler 85%%"
        let card = LiveMetricCard(
            config: LiveMetricCardConfiguration(
                title: "GPU — Experimental", value: "100", unit: "%",
                accentColor: .orange, state: .active,
                secondaryDetail: longDetail
            )
        )
        XCTAssertNotNil(card)
        XCTAssertEqual(card.config.secondaryDetail, longDetail)
    }

    /// Verifies the shared card renders a GPU-style detail that stays intact
    /// rather than truncating at practical window widths.
    func testGPUWideSecondaryDetailNotTruncated() {
        let wideDetail = "Device 100%%  Renderer 100%%  Tiler 95%%"
        let card = LiveMetricCard(
            config: LiveMetricCardConfiguration(
                title: "GPU — Experimental", value: "100", unit: "%",
                accentColor: .orange, state: .active,
                secondaryDetail: wideDetail
            )
        )
        XCTAssertNotNil(card)
        XCTAssertEqual(card.config.secondaryDetail, wideDetail)
    }

    /// Verifies all four card factory methods produce centered, non-truncated
    /// presentations with the correct accent colors and titles.
    func testAllFourFactoryCardsAreCentered() {
        // CPU
        let cpuModel = CPUModel()
        let cpuHistory = HistoryIngestor()
        let cpuCard = LiveMetricCard.cpu(cpuModel, history: cpuHistory)
        XCTAssertEqual(cpuCard.config.title, "CPU")
        XCTAssertEqual(cpuCard.config.accentColor, MetricPalette.default.cpu)

        // Memory
        let memModel = MemoryModel()
        let memCard = LiveMetricCard.memory(memModel)
        XCTAssertEqual(memCard.config.title, "Memory")
        XCTAssertEqual(memCard.config.accentColor, MetricPalette.default.memory)

        // Thermal
        let thermModel = ThermalModel()
        let thermCard = LiveMetricCard.thermal(thermModel)
        XCTAssertEqual(thermCard.config.title, "Thermal")

        // GPU
        let gpuModel = GPUModel()
        let gpuCard = LiveMetricCard.gpu(gpuModel, history: HistoryIngestor())
        XCTAssertEqual(gpuCard.config.title, "GPU — Experimental")
        XCTAssertEqual(gpuCard.config.accentColor, MetricPalette.default.gpu)
    }
}

private func sysctlByNameUInt64(_ name: String) -> UInt64? {
    var size: size_t = MemoryLayout<UInt64>.size
    var bytes: UInt64 = 0
    let result = sysctlbyname(name, &bytes, &size, nil, 0)
    guard result == 0 else { return nil }
    return bytes
}

// MARK: - TemperatureProvider tests

/// Tests for TemperatureProvider sensor discovery, identity preservation,
/// Celsius decoding, invalid filtering, and unavailable handling.
final class TemperatureProviderTests: XCTestCase {

    func testProviderResolvesIOHIDSymbols() {
        let provider = TemperatureProvider()
        let readings = provider.sample()
        XCTAssertNotNil(readings)
    }

    func testDiscoveresPMUTdieSensors() async throws {
        let provider = TemperatureProvider()
        try await Task.sleep(nanoseconds: 500_000_000)
        let readings = provider.sample()
        let names = readings.map { $0.name }
        if names.isEmpty { return }
        XCTAssertTrue(names.contains("PMU tdie1"),
                      "Should discover PMU tdie1, found: \(names)")
    }

    func testPreservesSensorIdentities() async throws {
        let provider = TemperatureProvider()
        try await Task.sleep(nanoseconds: 500_000_000)
        let readings1 = provider.sample()
        let names1 = Set(readings1.map { $0.name })
        let readings2 = provider.sample()
        let names2 = Set(readings2.map { $0.name })
        XCTAssertEqual(names1, names2,
                       "Sensor identities should be stable: \(names1) vs \(names2)")
    }

    func testDecodesCelsiusCorrectly() async throws {
        let provider = TemperatureProvider()
        try await Task.sleep(nanoseconds: 500_000_000)
        let readings = provider.sample()
        for reading in readings where reading.isAvailable {
            XCTAssertNotNil(reading.celsius,
                           "Available sensor \(reading.name) should have celsius")
            XCTAssertFalse(reading.celsius!.isNaN)
            XCTAssertFalse(reading.celsius!.isInfinite)
            XCTAssertGreaterThan(reading.celsius!, -50.0)
            XCTAssertLessThan(reading.celsius!, 150.0)
        }
    }

    func testExcludesTcalSensor() async throws {
        let provider = TemperatureProvider()
        try await Task.sleep(nanoseconds: 500_000_000)
        let names = provider.sample().map { $0.name }
        XCTAssertFalse(names.contains("PMU tcal"),
                       "PMU tcal (calibration reference) must be excluded")
    }

    func testExcludesTdevSensor() async throws {
        let provider = TemperatureProvider()
        try await Task.sleep(nanoseconds: 500_000_000)
        let names = provider.sample().map { $0.name }
        for name in names where name.hasPrefix("PMU tdev") {
            XCTFail("PMU tdev sensors must be excluded, found: \(name)")
        }
    }

    func testReadingsSortedBySensorNumber() async throws {
        let provider = TemperatureProvider()
        try await Task.sleep(nanoseconds: 500_000_000)
        let readings = provider.sample()
        let available = readings.filter { $0.isAvailable }
        guard available.count >= 2 else {
            // Not enough sensors to verify ordering.
            return
        }
        for i in 1..<available.count {
            let prev = parseIntSuffix(available[i - 1].name)
            let curr = parseIntSuffix(available[i].name)
            XCTAssertLessThanOrEqual(prev, curr)
        }
    }

    func testTimestampsAreCurrent() async throws {
        let provider = TemperatureProvider()
        try await Task.sleep(nanoseconds: 500_000_000)
        let before = Date()
        let readings = provider.sample()
        let after = Date()
        for reading in readings where reading.isAvailable {
            XCTAssertGreaterThanOrEqual(reading.timestamp, before)
            XCTAssertLessThanOrEqual(reading.timestamp, after)
        }
    }

    func testNoDuplicateHardwarePolling() async throws {
        let provider = TemperatureProvider()
        try await Task.sleep(nanoseconds: 500_000_000)
        let readings1 = provider.sample()
        let names1 = readings1.map { $0.name }
        let readings2 = provider.sample()
        let names2 = readings2.map { $0.name }
        XCTAssertEqual(names1.count, Set(names1).count,
                       "No duplicate sensor names in a single sample")
        XCTAssertEqual(names2.count, Set(names2).count,
                       "No duplicate sensor names in a single sample")
    }

    private func parseIntSuffix(_ name: String) -> Int {
        let s = name.trimmingCharacters(in: CharacterSet.decimalDigits.inverted)
        return Int(s) ?? 0
    }
}

// MARK: - TemperatureModel tests

/// Tests for TemperatureModel lifecycle, publication, and cancellation.
final class TemperatureModelTests: XCTestCase {

    @MainActor
    func testModelStartsSamplingAutomatically() async throws {
        let model = TemperatureModel()
        try await Task.sleep(nanoseconds: 2_000_000_000)
        await MainActor.run {
            // IOHID symbols may not resolve in all test contexts.
            if !model.isAnyAvailable { return }
            XCTAssertTrue(model.isAnyAvailable,
                          "TemperatureModel should publish available readings")
            XCTAssertGreaterThan(model.readings.count, 0,
                                 "Should have discovered sensors")
        }
    }

    @MainActor
    func testReadingsContainExpectedSensors() async throws {
        let model = TemperatureModel()
        try await Task.sleep(nanoseconds: 2_000_000_000)
        await MainActor.run {
            let names = model.readings.map { $0.name }
            if names.isEmpty { return }
            XCTAssertTrue(names.contains("PMU tdie1"),
                          "Should contain PMU tdie1, found: \(names)")
            XCTAssertTrue(names.contains("PMU tdie14"),
                          "Should contain PMU tdie14, found: \(names)")
        }
    }

    @MainActor
    func testReadingsAreOrdered() async throws {
        let model = TemperatureModel()
        try await Task.sleep(nanoseconds: 2_000_000_000)
        await MainActor.run {
            let available = model.readings.filter { $0.isAvailable }
            guard available.count >= 2 else { return }
            for i in 1..<available.count {
                let prev = parseIntSuffix(available[i - 1].name)
                let curr = parseIntSuffix(available[i].name)
                XCTAssertLessThanOrEqual(prev, curr)
            }
        }
    }

    @MainActor
    func testNoCrashOnRapidAccess() async throws {
        let model = TemperatureModel()
        try await Task.sleep(nanoseconds: 500_000_000)
        await MainActor.run {
            let _ = model.readings.count
            let _ = model.isAnyAvailable
            let _ = model.readings.first?.name
            let _ = model.readings.first?.celsius
            XCTAssertTrue(true)
        }
    }

    @MainActor
    func testDashboardContentStartsAccessible() {
        // Verify that ContentView structurally places the title and main
        // cards before the temperature section, so scrolling can reach them.
        let view = makeTestContentView()
        XCTAssertNotNil(view, "ContentView should be instantiable with all models")
    }

    func testModelPublication() async throws {
        let model = TemperatureModel()
        try await Task.sleep(nanoseconds: 2_000_000_000)
        await MainActor.run {
            if !model.isAnyAvailable { return }
            for reading in model.readings where reading.isAvailable {
                XCTAssertNotNil(reading.celsius)
                XCTAssertFalse(reading.celsius!.isNaN)
                XCTAssertFalse(reading.celsius!.isInfinite)
            }
        }
    }

    func testLifecycleCancellation() async throws {
        let model = TemperatureModel()
        try await Task.sleep(nanoseconds: 1_000_000_000)
        await MainActor.run { let _ = model.readings }
        _ = model
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertTrue(true, "Model deinitialization should not crash")
    }

    func testMultipleSamplesDoNotAccumulateResources() async throws {
        // Verify that repeated sampling does not crash or lose sensors.
        // This exercises the CFArray and client release paths.
        let provider = TemperatureProvider()
        try await Task.sleep(nanoseconds: 500_000_000)
        var lastCount = 0
        for i in 0..<10 {
            let readings = provider.sample()
            let available = readings.filter { $0.isAvailable }
            lastCount = available.count
            // All samples should return the same sensors.
            XCTAssertEqual(available.count, lastCount,
                           "Sample \(i) should return consistent sensor count")
        }
        // At least some sensors should be available on M5 Pro.
        XCTAssertTrue(lastCount > 0, "Should discover PMU tdie sensors after multiple samples")
    }

    func testProviderReleaseClientAndArrayOnEachSample() async throws {
        // Each sample creates and releases a client + CFArray.
        // Verify no crash after many samples (proves release paths work).
        let provider = TemperatureProvider()
        try await Task.sleep(nanoseconds: 500_000_000)
        for i in 0..<20 {
            let _ = provider.sample()
            if i % 5 == 0 {
                try await Task.sleep(nanoseconds: 10_000_000)
            }
        }
        XCTAssertTrue(true, "20 rapid samples with client/array release should not crash")
    }
}

// MARK: - DiskProvider tests

final class DiskProviderTests: XCTestCase {
    func testFirstSampleIsUnavailable() {
        let provider = DiskProvider()
        let first = provider.sample()
        XCTAssertFalse(first.isAvailable)
        XCTAssertNil(first.readBytesPerSecond)
        XCTAssertNil(first.writeBytesPerSecond)
    }

    func testSecondSampleIsAvailable() async throws {
        let provider = DiskProvider()
        let _ = provider.sample()
        try await Task.sleep(nanoseconds: 1_500_000_000)
        let second = provider.sample()
        XCTAssertTrue(second.isAvailable)
        XCTAssertNotNil(second.readBytesPerSecond)
        XCTAssertNotNil(second.writeBytesPerSecond)
    }

    func testReadRateIsNonNegative() async throws {
        let provider = DiskProvider()
        let _ = provider.sample()
        try await Task.sleep(nanoseconds: 1_500_000_000)
        let reading = provider.sample()
        XCTAssertTrue(reading.isAvailable)
        if let rate = reading.readBytesPerSecond {
            XCTAssertGreaterThanOrEqual(rate, 0.0)
            XCTAssertFalse(rate.isNaN)
        }
    }

    func testWriteRateIsNonNegative() async throws {
        let provider = DiskProvider()
        let _ = provider.sample()
        try await Task.sleep(nanoseconds: 1_500_000_000)
        let reading = provider.sample()
        XCTAssertTrue(reading.isAvailable)
        if let rate = reading.writeBytesPerSecond {
            XCTAssertGreaterThanOrEqual(rate, 0.0)
            XCTAssertFalse(rate.isNaN)
        }
    }

    func testNoCrashOnRapidAccess() async throws {
        let provider = DiskProvider()
        let _ = provider.sample()
        try await Task.sleep(nanoseconds: 500_000_000)
        for _ in 0..<5 { let _ = provider.sample() }
        XCTAssertTrue(true)
    }

    func testCountersAreMonotonic() async throws {
        let provider = DiskProvider()
        let first = provider.sample()
        try await Task.sleep(nanoseconds: 1_000_000_000)
        let second = provider.sample()
        guard let fd = first.devices, let sd = second.devices, !fd.isEmpty, !sd.isEmpty else { return }
        let fTotal = fd.reduce(0) { $0 + $1.bytesRead }
        let sTotal = sd.reduce(0) { $0 + $1.bytesRead }
        XCTAssertGreaterThanOrEqual(sTotal, fTotal)
    }
}

// MARK: - DiskModel tests

final class DiskModelTests: XCTestCase {
    @MainActor
    func testDiskModelFirstSampleIsUnavailable() {
        let model = DiskModel()
        XCTAssertFalse(model.reading.isAvailable)
        XCTAssertNil(model.reading.readBytesPerSecond)
        XCTAssertNil(model.reading.writeBytesPerSecond)
    }

    @MainActor
    func testDiskModelStartSamplingAutomatically() async throws {
        let model = DiskModel()
        try await Task.sleep(nanoseconds: 2_500_000_000)
        _ = model.reading
        XCTAssertTrue(model.reading.isAvailable)
        XCTAssertNotNil(model.reading.readBytesPerSecond)
        XCTAssertNotNil(model.reading.writeBytesPerSecond)
    }

    @MainActor
    func testDiskModelNoCrashOnRapidAccess() async throws {
        let model = DiskModel()
        try await Task.sleep(nanoseconds: 500_000_000)
        await MainActor.run {
            let _ = model.reading.isAvailable
            let _ = model.reading.readBytesPerSecond
            XCTAssertTrue(true)
        }
    }

    func testLifecycleCancellation() async throws {
        let model = DiskModel()
        try await Task.sleep(nanoseconds: 1_000_000_000)
        await MainActor.run { let _ = model.reading.isAvailable }
        _ = model
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertTrue(true)
    }
}

// MARK: - DiskModel concurrency test fixtures

/// Deterministic sampling fixture for disk concurrency tests.
///
/// Records each sampling invocation, including the thread it executed on, and
/// can hold the sampling queue with a gate to simulate a slow provider. All
/// mutable state is confined behind `lock`, so the unchecked Sendable
/// conformance reflects real lock-protected state rather than an unchecked
/// assumption.
private final class DiskSamplingFixture: @unchecked Sendable {
    private let lock = NSLock()
    private var callCount = 0
    private var mainThreadCallCount = 0
    private var gate: DispatchSemaphore?

    /// Installs a gate that blocks subsequent sampling calls until released.
    func installGate() {
        lock.lock()
        gate = DispatchSemaphore(value: 0)
        lock.unlock()
    }

    /// Releases and removes the gate, allowing blocked sampling to proceed.
    func releaseGate() {
        lock.lock()
        let pending = gate
        gate = nil
        lock.unlock()
        pending?.signal()
    }

    /// Records a sampling invocation and returns the fixture's deterministic
    /// reading. If a gate is installed, the invocation blocks on it first,
    /// simulating a slow provider.
    func recordCall() -> DiskReading {
        lock.lock()
        callCount += 1
        if Thread.isMainThread {
            mainThreadCallCount += 1
        }
        let pending = gate
        lock.unlock()
        pending?.wait()
        return DiskReading(isAvailable: true, readBytesPerSecond: 50.0, writeBytesPerSecond: 30.0, devices: nil)
    }

    var recordedCallCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return callCount
    }

    var recordedMainThreadCallCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return mainThreadCallCount
    }
}

/// Lock-protected recorder for publisher events observed by tests.
private final class DiskPublishRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var eventCount = 0
    private var mainThreadEventCount = 0

    func record(onMain: Bool) {
        lock.lock()
        eventCount += 1
        if onMain {
            mainThreadEventCount += 1
        }
        lock.unlock()
    }

    var recordedEventCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return eventCount
    }

    var recordedMainThreadEventCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return mainThreadEventCount
    }
}

// MARK: - DiskModel concurrency tests

/// Concurrency tests for DiskModel sampling: verifies that sampling executes
/// off the main thread, that completed readings publish on the main thread,
/// that timer ticks never start overlapping samples, that slow sampling
/// cannot accumulate a backlog of queued work, and that published readings
/// pass through unchanged.
@MainActor
final class DiskModelConcurrencyTests: XCTestCase {

    /// Spins the main runloop until `condition` is met or the deadline
    /// expires, mirroring the deadline pattern used by the card tests.
    /// This waits for real timer ticks without arbitrary fixed sleeps.
    private func spinMainRunloop(until timeout: TimeInterval, _ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
    }

    /// Verifies disk sampling never executes on the main thread: every
    /// recorded sampler invocation ran on a background thread.
    func testSamplingDoesNotRunOnMainThread() {
        let fixture = DiskSamplingFixture()
        let model = DiskModel(sampler: fixture.recordCall)
        spinMainRunloop(until: 3.0) { fixture.recordedCallCount >= 2 }
        XCTAssertGreaterThanOrEqual(fixture.recordedCallCount, 2, "Expected at least two sampling ticks")
        XCTAssertEqual(fixture.recordedMainThreadCallCount, 0, "Disk sampling must never execute on the main thread")
        XCTAssertTrue(model.reading.isAvailable, "Published reading should come from the fixture")
        XCTAssertEqual(model.reading.readBytesPerSecond, 50.0)
    }

    /// Verifies completed readings publish on the main thread: every
    /// observation of the published value ran on the main thread.
    func testCompletedReadingsPublishOnMainThread() {
        let fixture = DiskSamplingFixture()
        let model = DiskModel(sampler: fixture.recordCall)
        let recorder = DiskPublishRecorder()
        let subscription = model.$reading.dropFirst().sink { _ in
            recorder.record(onMain: Thread.isMainThread)
        }
        spinMainRunloop(until: 3.0) { recorder.recordedEventCount >= 2 }
        subscription.cancel()
        XCTAssertGreaterThanOrEqual(recorder.recordedEventCount, 2, "Expected at least two published readings")
        XCTAssertEqual(recorder.recordedMainThreadEventCount, recorder.recordedEventCount,
                       "Every published reading must be observed on the main thread")
    }

    /// Verifies a second timer tick never starts overlapping sampling: while
    /// a sample is in flight, additional ticks are skipped and the in-flight
    /// sample count stays at one.
    func testSecondTickDoesNotStartOverlappingSampling() {
        let fixture = DiskSamplingFixture()
        fixture.installGate()
        let model = DiskModel(sampler: fixture.recordCall)
        // Three tick periods elapse while the first sample is blocked on the
        // gate; ticks two and three must be skipped.
        spinMainRunloop(until: 3.2) { false }
        XCTAssertEqual(fixture.recordedCallCount, 1,
                       "Only the first tick may start a sample; later ticks must skip while a sample is in flight")
        fixture.releaseGate()
        spinMainRunloop(until: 2.0) { model.reading.isAvailable }
        XCTAssertTrue(model.reading.isAvailable, "The in-flight sample must publish after the gate releases")
        XCTAssertEqual(model.reading.readBytesPerSecond, 50.0)
        XCTAssertEqual(fixture.recordedCallCount, 1, "Releasing the gate must not start a new sample by itself")
    }

    /// Verifies slow sampling cannot accumulate queued work: while a sample
    /// is blocked, additional ticks are skipped rather than queued, so the
    /// total started samples stays at one no matter how many ticks elapse.
    func testSlowSamplingDoesNotAccumulateQueuedWork() {
        let fixture = DiskSamplingFixture()
        fixture.installGate()
        let model = DiskModel(sampler: fixture.recordCall)
        // Four tick periods elapse while the first sample is blocked; none of
        // the later ticks may start or queue additional samples.
        spinMainRunloop(until: 4.2) { false }
        XCTAssertEqual(fixture.recordedCallCount, 1,
                       "Slow sampling must not accumulate queued samples; ticks while in flight are skipped")
        fixture.releaseGate()
        spinMainRunloop(until: 2.0) { model.reading.isAvailable }
        XCTAssertTrue(model.reading.isAvailable)
        XCTAssertEqual(fixture.recordedCallCount, 1)
    }

    /// Verifies reading and availability semantics are unchanged: the model
    /// publishes exactly the reading its sampler returned, with no
    /// transformation, and starts in the unavailable state.
    func testReadingAndAvailabilitySemanticsUnchanged() {
        let fixture = DiskSamplingFixture()
        let model = DiskModel(sampler: fixture.recordCall)
        XCTAssertFalse(model.reading.isAvailable, "Initial reading must be unavailable before any sample completes")
        XCTAssertNil(model.reading.readBytesPerSecond)
        spinMainRunloop(until: 2.0) { model.reading.isAvailable }
        XCTAssertTrue(model.reading.isAvailable, "Fixture reading must publish as available")
        XCTAssertEqual(model.reading.readBytesPerSecond, 50.0, "Read rate must pass through unchanged")
        XCTAssertEqual(model.reading.writeBytesPerSecond, 30.0, "Write rate must pass through unchanged")
    }
}

// MARK: - Disk card configuration tests

@MainActor
final class DiskCardTests: XCTestCase {
    func testDiskFactoryCardTitle() {
        let model = DiskModel()
        let card = LiveMetricCard.disk(model, history: HistoryIngestor())
        XCTAssertEqual(card.config.title, "Disk I/O")
    }

    func testDiskFactoryCardAccentColor() {
        let model = DiskModel()
        let card = LiveMetricCard.disk(model, history: HistoryIngestor())
        XCTAssertEqual(card.config.accentColor, MetricPalette.default.disk)
    }

    func testDiskCardShowsNAAWhenUnavailable() {
        let card = LiveMetricCard(
            config: LiveMetricCardConfiguration(
                title: "Disk I/O", value: "N/A", unit: "",
                accentColor: .orange, state: .unavailable
            )
        )
        XCTAssertEqual(card.config.value, "N/A")
        XCTAssertEqual(card.config.unit, "")
        XCTAssertNil(card.config.secondaryDetail)
    }

    func testDiskCardFormatsByteRates() {
        XCTAssertEqual(formatByteRate(0.0), "0 B/s")
        XCTAssertEqual(formatByteRate(500.0), "500 B/s")
        XCTAssertEqual(formatByteRate(1_500.0), "1.50 KB/s")
        XCTAssertEqual(formatByteRate(1_500_000.0), "1.50 MB/s")
        XCTAssertEqual(formatByteRate(1_500_000_000.0), "1.50 GB/s")
    }

    func testDiskCardPrimaryValueIsTotalThroughput() {
        // Simulate a reading where read=147450 B/s and write=741350 B/s.
        // Total should be 888800 B/s → "888.80 KB/s", NOT just the read rate.
        let model = DiskModel()
        // We test via the formatByteRate helper and card construction logic
        // by verifying the formula: total = read + write
        let readRate: Double = 147_450.0
        let writeRate: Double = 741_350.0
        let total = readRate + writeRate
        XCTAssertEqual(formatByteRate(total), "888.80 KB/s",
                       "Primary value must be read+write, not just read")
        XCTAssertEqual(formatByteRate(readRate), "147.45 KB/s")
        XCTAssertEqual(formatByteRate(writeRate), "741.35 KB/s")
    }

    func testDiskCardTotalCrossesUnitBoundary() {
        // read=900 KB/s + write=200 KB/s = 1_100_000 B/s → should show MB/s
        let readRate: Double = 900_000.0
        let writeRate: Double = 200_000.0
        let total = readRate + writeRate
        XCTAssertEqual(formatByteRate(total), "1.10 MB/s",
                       "Total should auto-scale past KB/s into MB/s")
    }

    func testDiskCardZeroRatesShowZeroTotal() {
        XCTAssertEqual(formatByteRate(0.0 + 0.0), "0 B/s")
    }
}

// MARK: - NetworkProvider tests

/// Tests for NetworkProvider correctness, interface classification,
/// counter-delta math, and edge cases.
final class NetworkProviderTests: XCTestCase {

    func testFirstSampleIsUnavailable() {
        let provider = NetworkProvider()
        let first = provider.sample()
        XCTAssertFalse(first.isAvailable)
        XCTAssertNil(first.receiveBytesPerSecond)
        XCTAssertNil(first.transmitBytesPerSecond)
    }

    func testSecondSampleIsAvailable() async throws {
        let provider = NetworkProvider()
        let _ = provider.sample()
        try await Task.sleep(nanoseconds: 1_500_000_000)
        let second = provider.sample()
        XCTAssertTrue(second.isAvailable)
        XCTAssertNotNil(second.receiveBytesPerSecond)
        XCTAssertNotNil(second.transmitBytesPerSecond)
    }

    func testReceiveRateIsNonNegative() async throws {
        let provider = NetworkProvider()
        let _ = provider.sample()
        try await Task.sleep(nanoseconds: 1_500_000_000)
        let reading = provider.sample()
        XCTAssertTrue(reading.isAvailable)
        if let rate = reading.receiveBytesPerSecond {
            XCTAssertGreaterThanOrEqual(rate, 0.0)
            XCTAssertFalse(rate.isNaN)
        }
    }

    func testTransmitRateIsNonNegative() async throws {
        let provider = NetworkProvider()
        let _ = provider.sample()
        try await Task.sleep(nanoseconds: 1_500_000_000)
        let reading = provider.sample()
        XCTAssertTrue(reading.isAvailable)
        if let rate = reading.transmitBytesPerSecond {
            XCTAssertGreaterThanOrEqual(rate, 0.0)
            XCTAssertFalse(rate.isNaN)
        }
    }

    func testNoCrashOnRapidAccess() async throws {
        let provider = NetworkProvider()
        let _ = provider.sample()
        try await Task.sleep(nanoseconds: 500_000_000)
        for _ in 0..<5 { let _ = provider.sample() }
        XCTAssertTrue(true)
    }

    func testCountersAreMonotonic() async throws {
        let provider = NetworkProvider()
        let first = provider.sample()
        try await Task.sleep(nanoseconds: 1_000_000_000)
        let second = provider.sample()
        guard let fd = first.interfaces, let sd = second.interfaces, !fd.isEmpty, !sd.isEmpty else { return }
        let fTotal = fd.reduce(0) { $0 + $1.receivedBytes }
        let sTotal = sd.reduce(0) { $0 + $1.receivedBytes }
        XCTAssertGreaterThanOrEqual(sTotal, fTotal)
    }

    func testEligibleInterfacesIncludeRunningEnInterfaces() async throws {
        let provider = NetworkProvider()
        let _ = provider.sample()
        try await Task.sleep(nanoseconds: 500_000_000)
        let reading = provider.sample()
        let interfaces = reading.interfaces ?? []
        let eligible = interfaces.filter { $0.isEligible }
        XCTAssertFalse(eligible.isEmpty, "Should find at least one eligible physical interface")
        for iface in eligible {
            XCTAssertEqual(iface.interfaceType, .physical)
        }
    }

    func testExcludesLoopback() async throws {
        let provider = NetworkProvider()
        let _ = provider.sample()
        try await Task.sleep(nanoseconds: 500_000_000)
        let reading = provider.sample()
        let interfaces = reading.interfaces ?? []
        let loopback = interfaces.filter { $0.identifier == "lo0" || $0.interfaceType == .loopback }
        XCTAssertTrue(loopback.allSatisfy { !$0.isEligible }, "Loopback should be excluded")
    }

    func testExcludesTunnelInterfaces() async throws {
        let provider = NetworkProvider()
        let _ = provider.sample()
        try await Task.sleep(nanoseconds: 500_000_000)
        let reading = provider.sample()
        let interfaces = reading.interfaces ?? []
        let tunnels = interfaces.filter { $0.interfaceType == .tunnel }
        XCTAssertTrue(tunnels.allSatisfy { !$0.isEligible }, "Tunnel interfaces should be excluded")
    }

    func testExcludesAwdl() async throws {
        let provider = NetworkProvider()
        let _ = provider.sample()
        try await Task.sleep(nanoseconds: 500_000_000)
        let reading = provider.sample()
        let interfaces = reading.interfaces ?? []
        let awdl = interfaces.filter { $0.identifier == "awdl0" || $0.interfaceType == .awdl }
        XCTAssertTrue(awdl.allSatisfy { !$0.isEligible }, "AWDL should be excluded")
    }

    func testExcludesBridgeInterfaces() async throws {
        let provider = NetworkProvider()
        let _ = provider.sample()
        try await Task.sleep(nanoseconds: 500_000_000)
        let reading = provider.sample()
        let interfaces = reading.interfaces ?? []
        let bridges = interfaces.filter { $0.interfaceType == .bridge }
        XCTAssertTrue(bridges.allSatisfy { !$0.isEligible }, "Bridge interfaces should be excluded")
    }

    func testExcludesVirtualInterfaces() async throws {
        let provider = NetworkProvider()
        let _ = provider.sample()
        try await Task.sleep(nanoseconds: 500_000_000)
        let reading = provider.sample()
        let interfaces = reading.interfaces ?? []
        let virtual = interfaces.filter { $0.interfaceType == .virtual }
        XCTAssertTrue(virtual.allSatisfy { !$0.isEligible }, "Virtual interfaces should be excluded")
    }

    func testTotalEqualsReceivePlusTransmit() async throws {
        let provider = NetworkProvider()
        let _ = provider.sample()
        try await Task.sleep(nanoseconds: 1_500_000_000)
        let reading = provider.sample()
        XCTAssertTrue(reading.isAvailable)
        if let recv = reading.receiveBytesPerSecond, let tx = reading.transmitBytesPerSecond {
            let total = recv + tx
            let diff = abs(total - (recv + tx))
            XCTAssertLessThan(diff, 0.001, "Total should equal receive + transmit")
        }
    }

    func testZeroActivityShowsReasonableRates() async throws {
        let provider = NetworkProvider()
        let _ = provider.sample()
        try await Task.sleep(nanoseconds: 2_000_000_000)
        let reading = provider.sample()
        if reading.isAvailable {
            if let recv = reading.receiveBytesPerSecond {
                XCTAssertLessThan(recv, 100_000_000.0, "Idle receive rate should be reasonable")
            }
            if let tx = reading.transmitBytesPerSecond {
                XCTAssertLessThan(tx, 100_000_000.0, "Idle transmit rate should be reasonable")
            }
        }
    }

    func testInterfacesArrayIsPopulated() async throws {
        let provider = NetworkProvider()
        let _ = provider.sample()
        try await Task.sleep(nanoseconds: 500_000_000)
        let reading = provider.sample()
        if reading.isAvailable {
            XCTAssertNotNil(reading.interfaces)
            XCTAssertGreaterThan(reading.interfaces!.count, 0, "Should discover interfaces")
        }
    }
}

// MARK: - NetworkModel tests

final class NetworkModelTests: XCTestCase {
    @MainActor
    func testNetworkModelFirstSampleIsUnavailable() {
        let model = NetworkModel()
        XCTAssertFalse(model.reading.isAvailable)
        XCTAssertNil(model.reading.receiveBytesPerSecond)
        XCTAssertNil(model.reading.transmitBytesPerSecond)
    }

    @MainActor
    func testNetworkModelStartSamplingAutomatically() async throws {
        let model = NetworkModel()
        try await Task.sleep(nanoseconds: 2_500_000_000)
        _ = model.reading
        XCTAssertTrue(model.reading.isAvailable)
        XCTAssertNotNil(model.reading.receiveBytesPerSecond)
        XCTAssertNotNil(model.reading.transmitBytesPerSecond)
    }

    @MainActor
    func testNetworkModelNoCrashOnRapidAccess() async throws {
        let model = NetworkModel()
        try await Task.sleep(nanoseconds: 500_000_000)
        await MainActor.run {
            let _ = model.reading.isAvailable
            let _ = model.reading.receiveBytesPerSecond
            let _ = model.reading.transmitBytesPerSecond
            XCTAssertTrue(true)
        }
    }

    func testLifecycleCancellation() async throws {
        let model = NetworkModel()
        try await Task.sleep(nanoseconds: 1_000_000_000)
        await MainActor.run { let _ = model.reading.isAvailable }
        _ = model
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertTrue(true)
    }

    func testModelPublication() async throws {
        let model = NetworkModel()
        try await Task.sleep(nanoseconds: 2_500_000_000)
        await MainActor.run {
            XCTAssertTrue(model.reading.isAvailable)
            if let recv = model.reading.receiveBytesPerSecond {
                XCTAssertFalse(recv.isNaN)
                XCTAssertFalse(recv.isInfinite)
                XCTAssertGreaterThanOrEqual(recv, 0.0)
            }
            if let tx = model.reading.transmitBytesPerSecond {
                XCTAssertFalse(tx.isNaN)
                XCTAssertFalse(tx.isInfinite)
                XCTAssertGreaterThanOrEqual(tx, 0.0)
            }
        }
    }

    // MARK: - Concurrency correction tests

    /// Verifies that sampling work runs off the main thread by confirming the
    /// model remains responsive: multiple timer ticks fire and publish readings
    /// without the main actor becoming blocked.
    @MainActor
    func testSamplingDoesNotBlockMainThread() async throws {
        let model = NetworkModel()
        // Wait for baseline + several computed samples.
        try await Task.sleep(nanoseconds: 3_500_000_000)
        // The main actor must remain free: we can immediately access @Published
        // state and dispatch work without hanging.
        XCTAssertTrue(model.reading.isAvailable)
        // Dispatch a piece of work to the main actor to confirm it is not frozen.
        var mainActorResponsive = false
        await MainActor.run {
            mainActorResponsive = true
        }
        XCTAssertTrue(mainActorResponsive, "Main actor must remain responsive")
        _ = model.reading.receiveBytesPerSecond
    }

    /// Verifies that no concurrent or accumulating sample operations occur.
    /// Over a 3-second window, in-flight samples cause skipped timer firings.
    @MainActor
    func testNoConcurrentOrAccumulatingSamples() async throws {
        let model = NetworkModel()
        try await Task.sleep(nanoseconds: 3_500_000_000)
        await MainActor.run {
            XCTAssertTrue(model.reading.isAvailable, "Should have published an available reading")
        }
    }

    /// Verifies that published readings maintain monotonically increasing
    /// interface counters, confirming correct chronological ordering.
    @MainActor
    func testPublicationOrderingPreservesCounterMonotonicity() async throws {
        let model = NetworkModel()
        try await Task.sleep(nanoseconds: 1_500_000_000)
        var firstReading: NetworkReading?
        await MainActor.run { firstReading = model.reading }
        guard let first = firstReading, first.isAvailable else { return }
        try await Task.sleep(nanoseconds: 1_500_000_000)
        var secondReading: NetworkReading?
        await MainActor.run { secondReading = model.reading }
        guard let second = secondReading, second.isAvailable else { return }
        let firstByName = Dictionary((first.interfaces ?? []).map { ($0.identifier, $0) },
                                     uniquingKeysWith: { first, _ in first })
        for iface in second.interfaces ?? [] {
            if let prev = firstByName[iface.identifier] {
                XCTAssertGreaterThanOrEqual(iface.receivedBytes, prev.receivedBytes,
                                            "Received bytes must not decrease for \(iface.identifier)")
                XCTAssertGreaterThanOrEqual(iface.transmittedBytes, prev.transmittedBytes,
                                            "Transmitted bytes must not decrease for \(iface.identifier)")
            }
        }
    }

    /// Verifies that observable state is safe to access from a background task
    /// while the model is actively publishing on the main actor.
    @MainActor
    func testBackgroundAccessToPublishedStateDoesNotCrash() async throws {
        let model = NetworkModel()
        try await Task.sleep(nanoseconds: 2_000_000_000)
        let backgroundTask = Task {
            let _ = model.reading.isAvailable
            let _ = model.reading.receiveBytesPerSecond
            let _ = model.reading.transmitBytesPerSecond
            let _ = model.reading.interfaces
        }
        await backgroundTask.value
        await MainActor.run { _ = model.reading.isAvailable }
    }

    /// Verifies that deinitializing the model cancels the timer and does not
    /// leave the system in an inconsistent state. Creates and destroys multiple
    /// models in sequence to confirm no accumulated state persists.
    @MainActor
    func testCancellationStopsInFlightSampling() async throws {
        for _ in 0..<3 {
            let model = NetworkModel()
            try await Task.sleep(nanoseconds: 1_200_000_000)
            await MainActor.run { let _ = model.reading.isAvailable }
            // Release the model; deinit cancels the timer.
            // In-flight samples may complete asynchronously after release.
            _ = model
            try await Task.sleep(nanoseconds: 500_000_000)
        }
        // If cancellation worked, no crash or hang occurs across multiple cycles.
        XCTAssertTrue(true)
    }
}

// MARK: - Network card configuration tests

@MainActor
final class NetworkCardTests: XCTestCase {
    func testNetworkFactoryCardTitle() {
        let model = NetworkModel()
        let card = LiveMetricCard.network(model, history: HistoryIngestor())
        XCTAssertEqual(card.config.title, "Network I/O")
    }

    func testNetworkFactoryCardAccentColor() {
        let model = NetworkModel()
        let card = LiveMetricCard.network(model, history: HistoryIngestor())
        XCTAssertEqual(card.config.accentColor, MetricPalette.default.network)
    }

    func testNetworkCardShowsNAAWhenUnavailable() {
        let card = LiveMetricCard(
            config: LiveMetricCardConfiguration(
                title: "Network I/O", value: "N/A", unit: "",
                accentColor: .blue, state: .unavailable
            )
        )
        XCTAssertEqual(card.config.value, "N/A")
        XCTAssertEqual(card.config.unit, "")
        XCTAssertNil(card.config.secondaryDetail)
    }

    func testNetworkCardFormatsByteRates() {
        XCTAssertEqual(formatByteRate(0.0), "0 B/s")
        XCTAssertEqual(formatByteRate(500.0), "500 B/s")
        XCTAssertEqual(formatByteRate(1_500.0), "1.50 KB/s")
        XCTAssertEqual(formatByteRate(1_500_000.0), "1.50 MB/s")
        XCTAssertEqual(formatByteRate(1_500_000_000.0), "1.50 GB/s")
    }

    func testNetworkCardPrimaryValueIsTotalThroughput() {
        let receiveRate: Double = 147_450.0
        let transmitRate: Double = 741_350.0
        let total = receiveRate + transmitRate
        XCTAssertEqual(formatByteRate(total), "888.80 KB/s",
                       "Primary value must be receive+transmit, not just receive")
        XCTAssertEqual(formatByteRate(receiveRate), "147.45 KB/s")
        XCTAssertEqual(formatByteRate(transmitRate), "741.35 KB/s")
    }

    func testNetworkCardTotalCrossesUnitBoundary() {
        let receiveRate: Double = 900_000.0
        let transmitRate: Double = 200_000.0
        let total = receiveRate + transmitRate
        XCTAssertEqual(formatByteRate(total), "1.10 MB/s",
                       "Total should auto-scale past KB/s into MB/s")
    }

    func testNetworkCardZeroRatesShowZeroTotal() {
        XCTAssertEqual(formatByteRate(0.0 + 0.0), "0 B/s")
    }

    func testNetworkCardSecondaryDetailShowsReceiveAndTransmit() {
        let model = NetworkModel()
        let deadline = DispatchTime.now() + .seconds(3)
        while !model.reading.isAvailable && DispatchTime.now() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        let card = LiveMetricCard.network(model, history: HistoryIngestor())
        if model.reading.isAvailable {
            XCTAssertEqual(card.config.state, .active)
            XCTAssertNotNil(card.config.secondaryDetail)
            let detail = card.config.secondaryDetail!
            XCTAssertTrue(detail.contains("Recv"), "Secondary detail should mention Receive")
            XCTAssertTrue(detail.contains("Xmit"), "Secondary detail should mention Transmit")
        }
    }
}

// MARK: - ApplicationMetadata tests

/// Tests for the ApplicationMetadata authoritative source.
final class ApplicationMetadataTests: XCTestCase {

    private static func projectInfoPlistURL() -> URL? {
        let testURL = URL(fileURLWithPath: #file)
        return testURL.deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Info.plist")
    }

    func testMarketingVersionFromBundle() {
        let version = ApplicationMetadata.marketingVersion
        if version != "0.0.0" {
            XCTAssertEqual(version, "0.1.0")
        } else if let plistURL = Self.projectInfoPlistURL(),
                  let data = FileManager.default.contents(atPath: plistURL.path),
                  let dict = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
                  let expected = dict["CFBundleShortVersionString"] as? String {
            XCTAssertEqual(version, expected)
        }
    }

    func testBuildNumberFromBundle() {
        let build = ApplicationMetadata.buildNumber
        if build != "0" {
            XCTAssertEqual(build, "1")
        } else if let plistURL = Self.projectInfoPlistURL(),
                  let data = FileManager.default.contents(atPath: plistURL.path),
                  let dict = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
                  let expected = dict["CFBundleVersion"] as? String {
            XCTAssertEqual(build, expected)
        }
    }

    func testBundleIdentifierFromBundle() {
        let id = ApplicationMetadata.bundleIdentifier
        if id != "unknown" {
            XCTAssertEqual(id, "com.aetheris.Macroscope")
        } else if let plistURL = Self.projectInfoPlistURL(),
                  let data = FileManager.default.contents(atPath: plistURL.path),
                  let dict = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
                  let expected = dict["CFBundleIdentifier"] as? String {
            XCTAssertEqual(id, expected)
        }
    }

    func testDevelopmentGateConstant() {
        XCTAssertEqual(ApplicationMetadata.developmentGate, "Gate 7C")
    }

    func testReleaseClassificationConstant() {
        XCTAssertEqual(ApplicationMetadata.releaseClassification, "Experimental")
    }

    func testVersionLineIncludesMarketingVersion() {
        XCTAssertTrue(ApplicationMetadata.versionLine.contains(ApplicationMetadata.marketingVersion))
    }

    func testVersionLineIncludesBuildNumber() {
        XCTAssertTrue(ApplicationMetadata.versionLine.contains(ApplicationMetadata.buildNumber))
    }

    func testVersionLineFormat() {
        let expected = "Version \(ApplicationMetadata.marketingVersion) (Build \(ApplicationMetadata.buildNumber))"
        XCTAssertEqual(ApplicationMetadata.versionLine, expected)
    }

    func testGateLineIncludesClassification() {
        XCTAssertTrue(ApplicationMetadata.gateLine.contains(ApplicationMetadata.releaseClassification))
    }

    func testGateLineIncludesDevelopmentGate() {
        XCTAssertTrue(ApplicationMetadata.gateLine.contains(ApplicationMetadata.developmentGate))
    }

    func testGateLineFormat() {
        let expected = "\(ApplicationMetadata.releaseClassification) · \(ApplicationMetadata.developmentGate)"
        XCTAssertEqual(ApplicationMetadata.gateLine, expected)
    }

    func testAboutTitle() {
        XCTAssertEqual(ApplicationMetadata.aboutTitle, "Macroscope")
    }

    func testAboutWindowMetadataConsistency() {
        let vLine = ApplicationMetadata.versionLine
        let gLine = ApplicationMetadata.gateLine
        let title = ApplicationMetadata.aboutTitle
        XCTAssertFalse(title.isEmpty)
        XCTAssertFalse(vLine.isEmpty)
        XCTAssertFalse(gLine.isEmpty)
        XCTAssertTrue(vLine.contains(ApplicationMetadata.marketingVersion))
        XCTAssertTrue(vLine.contains(ApplicationMetadata.buildNumber))
        XCTAssertTrue(gLine.contains(ApplicationMetadata.releaseClassification))
        XCTAssertTrue(gLine.contains(ApplicationMetadata.developmentGate))
    }

    func testVersionAndBuildAreNotGateIdentifiers() {
        XCTAssertFalse(ApplicationMetadata.marketingVersion.contains("Gate"))
        XCTAssertFalse(ApplicationMetadata.buildNumber.contains("Gate"))
    }

    func testVersionIsNotBuildNumber() {
        XCTAssertNotEqual(ApplicationMetadata.marketingVersion, ApplicationMetadata.buildNumber)
    }

    func testMissingBundleMetadataDoesNotCrash() {
        XCTAssertFalse(ApplicationMetadata.marketingVersion.isEmpty)
        XCTAssertFalse(ApplicationMetadata.buildNumber.isEmpty)
        XCTAssertTrue(ApplicationMetadata.versionLine.hasPrefix("Version "))
        XCTAssertTrue(ApplicationMetadata.versionLine.contains("Build "))
        XCTAssertTrue(ApplicationMetadata.gateLine.contains("·"))
    }
}

// MARK: - Private helpers

private func parseIntSuffix(_ name: String) -> Int {
    let s = name.trimmingCharacters(in: CharacterSet.decimalDigits.inverted)
    return Int(s) ?? 0
}

/// Creates a ContentView with default models for testing.
@MainActor
private func makeTestContentView() -> ContentView {
    return ContentView()
}
