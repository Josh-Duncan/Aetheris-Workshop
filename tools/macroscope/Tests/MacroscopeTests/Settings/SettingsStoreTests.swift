import XCTest
@testable import Macroscope

/// Tests the persistence of the window full-screen flag through SettingsStore.
///
/// Uses an isolated, uniquely named UserDefaults suite and clears the whole
/// domain in setUp/tearDown, so the tests are hermetic and never touch the
/// real application defaults.
@MainActor
final class SettingsStoreTests: XCTestCase {

    private var suiteName: String = ""
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "MacroscopeTests.\(UUID().uuidString)"
        let created = UserDefaults(suiteName: suiteName)!
        created.removePersistentDomain(forName: suiteName)
        defaults = created
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        super.tearDown()
    }

    func testWindowFullScreenFlagRoundTripsThroughFreshStore() {
        // Instance A (the "first process") writes the flag into the suite.
        SettingsStore(defaults: defaults).setWindowIsFullScreen(true)

        // Instance B: a fresh store over the same suite (simulating a restart)
        // reads the persisted value, not the false default.
        let reader = SettingsStore(defaults: defaults)
        XCTAssertTrue(reader.windowIsFullScreen(),
                      "A persisted full-screen flag must survive into a fresh store")
    }

    func testMissingWindowFullScreenFlagReadsFalseByDefault() {
        // A clean suite with nothing written reads false (the default), proving
        // the round-trip above observes a real persisted value rather than a
        // default.
        let store = SettingsStore(defaults: defaults)
        XCTAssertFalse(store.windowIsFullScreen(),
                       "An unwritten full-screen flag must default to false")
    }
}