import SwiftUI

@main
struct MacroscopeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        WindowGroup {
            dashboardWindowContent()
        }
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About Macroscope") {
                    appDelegate.showAboutPanel()
                }
            }
        }
    }
}

/// Root content whose minimum width is used by the window scene.
func dashboardWindowContent() -> some View {
    ContentView()
        .background {
            if ProcessInfo.processInfo.environment["MACROSCOPE_WINDOW_DIAGNOSTICS"] != nil {
                DashboardWindowDiagnostics()
            }
        }
        .background(WindowStateBridge())
        .frame(minWidth: DashboardLayout.minimumWindowWidth)
}

/// Inspects the window's native sizing constraints when explicitly requested.
struct DashboardWindowDiagnostics: NSViewRepresentable {
    func makeNSView(context: Context) -> DashboardWindowDiagnosticsView {
        DashboardWindowDiagnosticsView()
    }

    func updateNSView(_ view: DashboardWindowDiagnosticsView, context: Context) {}
}

final class DashboardWindowDiagnosticsView: NSView {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        DispatchQueue.main.async { [weak window] in
            guard let window else { return }
            let diagnostic = ProcessInfo.processInfo.environment["MACROSCOPE_WINDOW_DIAGNOSTICS"]
            if diagnostic == "minimum" {
                let contentHeight = window.contentRect(forFrameRect: window.frame).height
                window.setContentSize(NSSize(width: DashboardLayout.minimumWindowWidth, height: contentHeight))
            } else if let diagnostic, diagnostic.contains("x") {
                let dimensions = diagnostic.split(separator: "x").compactMap { Double($0) }
                if dimensions.count == 2, dimensions.allSatisfy(\.isFinite),
                   dimensions[0] >= DashboardLayout.minimumWindowWidth, dimensions[1] > 0 {
                    window.setContentSize(NSSize(width: dimensions[0], height: dimensions[1]))
                } else {
                    NSLog("MACROSCOPE_WINDOW invalid inspection size: %@", diagnostic)
                }
            }
            NSLog("MACROSCOPE_WINDOW contentMinSize=%@ contentMaxSize=%@ frame=%@",
                  NSStringFromSize(window.contentMinSize),
                  NSStringFromSize(window.contentMaxSize),
                  NSStringFromRect(window.frame))
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak window] in
                guard let window else { return }
                NSLog("MACROSCOPE_WINDOW_AFTER_5S contentMinSize=%@ contentMaxSize=%@ frame=%@",
                      NSStringFromSize(window.contentMinSize),
                      NSStringFromSize(window.contentMaxSize),
                      NSStringFromRect(window.frame))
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
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 250),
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
