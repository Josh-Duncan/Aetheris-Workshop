import SwiftUI

/// Minimum usable window dimensions.
/// Below these, cards become difficult to read.
private let minWidth: CGFloat = 340
private let minHeight: CGFloat = 200

/// Threshold at which three cards sit side-by-side.
/// Below this width they reflow to a two-then-one column layout.
private let sideBySideThreshold: CGFloat = 600

/// Threshold at which two cards sit side-by-side (used when narrow < 600).
private let twoCardThreshold: CGFloat = 420

/// Gate 3 content view.
///
/// Displays the Macroscope title with live CPU, Memory, and Thermal metric cards.
/// All three models start sampling automatically on app launch; no user
/// interaction is required. The window is freely resizable — cards reflow
/// from a three-column layout (wide) to two-then-one (narrow) without clipping.
struct ContentView: View {
    @StateObject private var cpuModel = CPUModel()
    @StateObject private var memoryModel = MemoryModel()
    @StateObject private var thermalModel = ThermalModel()

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 20) {
                // Application title — small, non-intrusive.
                Text("Macroscope")
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .foregroundColor(.secondary)
                    .tracking(0.1)

                // Responsive card arrangement.
                // Three-column when >= 600 pt, two-column at >= 420 pt, stacked below.
                if geo.size.width >= sideBySideThreshold {
                    HStack(spacing: 20) {
                        LiveMetricCard.cpu(cpuModel)
                        LiveMetricCard.memory(memoryModel)
                        LiveMetricCard.thermal(thermalModel)
                    }
                } else if geo.size.width >= twoCardThreshold {
                    VStack(spacing: 16) {
                        HStack(spacing: 20) {
                            LiveMetricCard.cpu(cpuModel)
                            LiveMetricCard.memory(memoryModel)
                        }
                        LiveMetricCard.thermal(thermalModel)
                    }
                } else {
                    VStack(spacing: 16) {
                        LiveMetricCard.cpu(cpuModel)
                        LiveMetricCard.memory(memoryModel)
                        LiveMetricCard.thermal(thermalModel)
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
