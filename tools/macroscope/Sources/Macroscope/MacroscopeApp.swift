import SwiftUI

/// Gate 0 minimal native macOS application.
/// Displays only the word "Macroscope" in a freely resizable native window.
/// No telemetry, no graphs, no history, no controls.
struct ContentView: View {
    var body: some View {
        Text("Macroscope")
            .font(.title)
    }
}
