// WindowStateBridge — native window-state restoration for the main window.
//
// Mirrors the AppKit-bridge pattern used by DashboardWindowDiagnosticsView:
// an invisible NSView that, once attached to the hosting window, enables
// frame autosave, restores the persisted full-screen state exactly once, and
// observes the window's full-screen transitions to keep SettingsStore in sync.

import AppKit
import Foundation
import SwiftUI

/// Bridges the main window's native state (frame autosave + full screen)
/// into SettingsStore.
struct WindowStateBridge: NSViewRepresentable {
    func makeNSView(context: Context) -> WindowStateBridgeView {
        WindowStateBridgeView()
    }

    func updateNSView(_ view: WindowStateBridgeView, context: Context) {}
}

/// Attaches to the hosting window and applies the persisted window state.
final class WindowStateBridgeView: NSView {

    /// Observer tokens for the full-screen notifications of the observed window.
    private var observers: [NSObjectProtocol] = []

    /// One-shot guard so the full-screen restore can never fire twice.
    private var hasRestoredFullScreen = false

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        removeObservers()
        guard let window else { return }
        DispatchQueue.main.async { [weak self, weak window] in
            guard let self, let window else { return }
            self.attach(to: window)
        }
    }

    deinit {
        MainActor.assumeIsolated {
            self.removeObservers()
        }
    }

    /// Enables frame autosave, restores the persisted full-screen state once,
    /// and begins observing the window's full-screen transitions.
    private func attach(to window: NSWindow) {
        window.setFrameAutosaveName("MacroscopeMainWindow")
        restoreFullScreenStateIfNeeded(for: window)
        let center = NotificationCenter.default
        let enter = center.addObserver(
            forName: NSWindow.didEnterFullScreenNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.recordFullScreen(true)
            }
        }
        let exit = center.addObserver(
            forName: NSWindow.didExitFullScreenNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.recordFullScreen(false)
            }
        }
        observers = [enter, exit]
    }

    /// Restores the persisted full-screen state exactly once per window.
    private func restoreFullScreenStateIfNeeded(for window: NSWindow) {
        guard !hasRestoredFullScreen else { return }
        hasRestoredFullScreen = true
        let wasFullScreen = MainActor.assumeIsolated {
            SettingsStore.shared.windowIsFullScreen()
        }
        guard wasFullScreen else { return }
        if !window.styleMask.contains(.fullScreen) {
            window.toggleFullScreen(nil)
        }
    }

    /// Mirrors a full-screen transition back into SettingsStore.
    private func recordFullScreen(_ isFullScreen: Bool) {
        MainActor.assumeIsolated {
            SettingsStore.shared.setWindowIsFullScreen(isFullScreen)
        }
    }

    private func removeObservers() {
        let center = NotificationCenter.default
        for token in observers {
            center.removeObserver(token)
        }
        observers = []
    }
}