import SwiftUI

/// Gate 1 content view.
///
/// Displays the Macroscope title and a single live CPU metric card.
/// The CPU model starts sampling automatically on app launch; no user
/// interaction is required. The window remains freely resizable.
struct ContentView: View {
    @StateObject private var cpuModel = CPUModel()

    var body: some View {
        VStack(spacing: 20) {
            // Application title — small, non-intrusive.
            Text("Macroscope")
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .foregroundColor(.secondary)
                .tracking(0.1)

            // The one live metric card for Gate 1.
            LiveMetricCard.cpu(cpuModel)

            Spacer()
        }
        .padding(.horizontal, 24)
        .padding(.top, 28)
        // No fixed frame — the window is freely resizable.
    }
}
