import XCTest
import CoreGraphics
@testable import VisualRouterCore
@testable import VisualRouterPlatform

final class DisplayEnumeratorTests: XCTestCase {

    func testEnumerateDisplaysFindsAtLeastOneDisplay() {
        let enumerator = DisplayEnumerator()
        let displays = enumerator.enumerateDisplays()

        // On macOS running with a display or headless virtual display, active display list is populated
        XCTAssertFalse(displays.isEmpty, "Expected at least one connected display")

        if let mainDisplay = displays.first(where: { $0.isMain }) {
            XCTAssertGreaterThan(mainDisplay.resolution.width, 0)
            XCTAssertGreaterThan(mainDisplay.resolution.height, 0)
            XCTAssertGreaterThan(mainDisplay.refreshRate, 0)
            XCTAssertGreaterThan(mainDisplay.scaleFactor, 0)
            XCTAssertFalse(mainDisplay.name.isEmpty)
        } else {
            XCTFail("Expected exactly one main display")
        }
    }

    func testDisplayDestinationEquality() {
        let id1 = DisplayOutputID(1)
        let id2 = DisplayOutputID(2)

        let d1 = DisplayDestination(
            id: id1,
            name: "Built-in Display",
            resolution: CGSize(width: 2560, height: 1600),
            refreshRate: 120.0,
            colorSpaceName: "Display P3",
            connectionType: .builtIn,
            isConnected: true,
            isMain: true,
            scaleFactor: 2.0
        )

        let d2 = DisplayDestination(
            id: id1,
            name: "Built-in Display",
            resolution: CGSize(width: 2560, height: 1600),
            refreshRate: 120.0,
            colorSpaceName: "Display P3",
            connectionType: .builtIn,
            isConnected: true,
            isMain: true,
            scaleFactor: 2.0
        )

        let d3 = DisplayDestination(
            id: id2,
            name: "External HDMI",
            resolution: CGSize(width: 3840, height: 2160),
            refreshRate: 60.0,
            colorSpaceName: "sRGB",
            connectionType: .hdmi,
            isConnected: true,
            isMain: false,
            scaleFactor: 1.0
        )

        XCTAssertEqual(d1, d2)
        XCTAssertNotEqual(d1, d3)
        XCTAssertEqual(d1.hashValue, d2.hashValue)
    }

    func testDisplayConnectionTypes() {
        XCTAssertEqual(DisplayConnectionType.builtIn.rawValue, "builtIn")
        XCTAssertEqual(DisplayConnectionType.hdmi.rawValue, "hdmi")
        XCTAssertEqual(DisplayConnectionType.usbc.rawValue, "usbc")
        XCTAssertEqual(DisplayConnectionType.airplay.rawValue, "airplay")
    }
}
