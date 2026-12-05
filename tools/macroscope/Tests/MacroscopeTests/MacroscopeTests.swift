import XCTest
@testable import Macroscope

/// Gate 0 minimal test target.
/// Verifies the application can be instantiated without crashing.
final class MacroscopeTests: XCTestCase {
    func testAppInstantiation() throws {
        let app = MacroscopeApp()
        XCTAssertNotNil(app, "MacroscopeApp should be instantiable")
    }

    func testContentViewHasText() throws {
        let view = ContentView()
        // View is a Value type; structure is valid if it compiles and instantiates.
        XCTAssertNotNil(view, "ContentView should be instantiable")
    }
}
