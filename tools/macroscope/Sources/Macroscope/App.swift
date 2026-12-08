import SwiftUI

@main
struct MacroscopeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About Macroscope") {
                    appDelegate.showAboutPanel()
                }
            }
        }
    }
}

// MARK: - App Delegate

/// App delegate that manages the native macOS About window.
///
/// Provides the standard Macroscope → About Macroscope menu item
/// and opens a custom About window driven by ApplicationMetadata.
@MainActor
class AppDelegate: NSObject, NSApplicationDelegate {

    private var aboutWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // No special launch behaviour required.
    }

    // MARK: - About window

    /// Opens the About Macroscope window.
    /// Called from the Macroscope → About Macroscope menu command.
    func showAboutPanel() {
        if let win = aboutWindow {
            win.makeKeyAndOrderFront(nil)
            return
        }

        let vc = NSHostingController(rootView: AboutWindow())
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 280, height: 160),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "About Macroscope"
        win.isReleasedWhenClosed = false
        win.center()
        win.contentView = vc.view
        win.level = .floating // Keep above the main window while open
        self.aboutWindow = win
        win.makeKeyAndOrderFront(nil)
    }
}
