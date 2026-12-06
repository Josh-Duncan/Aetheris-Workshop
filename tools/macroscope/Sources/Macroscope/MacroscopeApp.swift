import SwiftUI

/// Minimum usable window dimensions.
/// Below these, cards become difficult to read.
private let minWidth: CGFloat = 340
private let minHeight: CGFloat = 200

/// Threshold at which four cards sit side-by-side.
/// Below this width they reflow to fewer columns.
private let fourCardThreshold: CGFloat = 780

/// Threshold at which three cards sit side-by-side with GPU below.
private let threeCardThreshold: CGFloat = 540

/// Threshold at which two cards sit side-by-side per row.
private let twoCardThreshold: CGFloat = 400

/// Gate 4 content view.
///
/// Displays the Macroscope title with live CPU, Memory, Thermal, and GPU
/// metric cards. All four models start sampling automatically on app launch;
/// no user interaction is required. The window is freely resizable — cards
/// reflow from a four-column layout (wide) to three-then-one, two-then-two,
/// or stacked (narrow) without clipping.
struct ContentView: View {
    @StateObject private var cpuModel = CPUModel()
    @StateObject private var memoryModel = MemoryModel()
    @StateObject private var thermalModel = ThermalModel()
    @StateObject private var gpuModel = GPUModel()

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 20) {
                // Application title — small, non-intrusive.
                Text("Macroscope")
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .foregroundColor(.secondary)
                    .tracking(0.1)

                // Responsive card arrangement.
                // Four-column when >= 780 pt.
                // Three-in-row + GPU below when >= 540 pt.
                // Two-then-two when >= 400 pt.
                // Stacked below.
                if geo.size.width >= fourCardThreshold {
                    HStack(spacing: 20) {
                        LiveMetricCard.cpu(cpuModel)
                        LiveMetricCard.memory(memoryModel)
                        LiveMetricCard.thermal(thermalModel)
                        LiveMetricCard.gpu(gpuModel)
                    }
                } else if geo.size.width >= threeCardThreshold {
                    VStack(spacing: 16) {
                        HStack(spacing: 20) {
                            LiveMetricCard.cpu(cpuModel)
                            LiveMetricCard.memory(memoryModel)
                            LiveMetricCard.thermal(thermalModel)
                        }
                        LiveMetricCard.gpu(gpuModel)
                    }
                } else if geo.size.width >= twoCardThreshold {
                    VStack(spacing: 16) {
                        HStack(spacing: 20) {
                            LiveMetricCard.cpu(cpuModel)
                            LiveMetricCard.memory(memoryModel)
                        }
                        HStack(spacing: 20) {
                            LiveMetricCard.thermal(thermalModel)
                            LiveMetricCard.gpu(gpuModel)
                        }
                    }
                } else {
                    VStack(spacing: 16) {
                        LiveMetricCard.cpu(cpuModel)
                        LiveMetricCard.memory(memoryModel)
                        LiveMetricCard.thermal(thermalModel)
                        LiveMetricCard.gpu(gpuModel)
                    }
                }

                Spacer(minLength: 16)
            }
            .padding(.horizontal, 24)
            .padding(.top, 28)
            .padding(.bottom, 20)
            // Minimum usable window size.
            .frame(minWidth: minWidth, maxWidth: .infinity,
                   minHeight: minHeight, maxHeight: .infinity)
        }
        // Allow vertical scrolling when content exceeds height.
        .scrollableWhenTall()
    }
}

// MARK: - Scrollable when tall

/// Extends SwiftUI.View to enable vertical scrolling only when the
/// content exceeds the available height, without affecting normal
/// layout at comfortable window sizes.
extension View {
    func scrollableWhenTall() -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            self
        }
        .scrollContentBackground(.hidden)
        .background(Color.clear)
        // Prevent the ScrollView from collapsing to intrinsic content size.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
