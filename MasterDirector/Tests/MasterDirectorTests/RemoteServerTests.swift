import XCTest
import Foundation
@testable import MasterDirectorEngine
@testable import MasterDirectorConduits

final class RemoteServerTests: XCTestCase {
    var matrix: ControlModulationMatrix!
    var server: MasterStudioRemoteServer!
    var testPort: UInt16 = 0

    override func setUp() {
        super.setUp()
        matrix = ControlModulationMatrix()
        // Bind OS-assigned ephemeral port (0) so parallel test execution never collides with EADDRINUSE.
        server = MasterStudioRemoteServer(port: 0, modulationMatrix: matrix)
        do {
            try server.start()
            testPort = server.boundPort
            XCTAssertGreaterThan(testPort, 0, "Expected OS-assigned ephemeral port")
        } catch {
            XCTFail("Failed to start test remote server: \(error)")
        }
    }

    override func tearDown() {
        server.stop()
        server = nil
        matrix = nil
        super.tearDown()
    }

    func testRemoteServerHTMLDelivery() async throws {
        guard let url = URL(string: "http://127.0.0.1:\(testPort)/") else {
            XCTFail("Invalid test URL")
            return
        }

        let (data, response) = try await URLSession.shared.data(from: url)
        guard let httpResponse = response as? HTTPURLResponse else {
            XCTFail("Response is not HTTP")
            return
        }

        XCTAssertEqual(httpResponse.statusCode, 200)
        XCTAssertTrue(httpResponse.value(forHTTPHeaderField: "Content-Type")?.contains("text/html") == true)

        let htmlString = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(htmlString.contains("MASTER DIRECTOR"))
        XCTAssertTrue(htmlString.contains("8-CHANNEL"))
        XCTAssertTrue(htmlString.contains("PANIC MUTE"))
    }

    func testRemoteServerTelemetryJSON() async throws {
        guard let url = URL(string: "http://127.0.0.1:\(testPort)/api/telemetry") else {
            XCTFail("Invalid test URL")
            return
        }

        let (data, response) = try await URLSession.shared.data(from: url)
        guard let httpResponse = response as? HTTPURLResponse else {
            XCTFail("Response is not HTTP")
            return
        }

        XCTAssertEqual(httpResponse.statusCode, 200)
        let jsonString = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(jsonString.contains("vuLeft"))
        XCTAssertTrue(jsonString.contains("PROGRAM"))
    }

    func testRemoteServerFaderDispatch() async throws {
        guard let url = URL(string: "http://127.0.0.1:\(testPort)/api/fader?ch=3&val=0.75") else {
            XCTFail("Invalid test URL")
            return
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            XCTFail("Response is not HTTP")
            return
        }

        XCTAssertEqual(httpResponse.statusCode, 200)
        let reply = String(decoding: data, as: UTF8.self)
        XCTAssertEqual(reply, "OK")

        // Value 0.75 should have modulated channel index 3
        let channelGain = matrix.currentState.audioChannelGains[3] ?? 0.0
        XCTAssertGreaterThan(channelGain, 0.0)
    }

    func testRemoteServerPanicTrigger() async throws {
        guard let url = URL(string: "http://127.0.0.1:\(testPort)/api/panic") else {
            XCTFail("Invalid test URL")
            return
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"

        let (_, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            XCTFail("Response is not HTTP")
            return
        }

        XCTAssertEqual(httpResponse.statusCode, 200)
        XCTAssertTrue(matrix.currentState.isEmergencyPanicActive)
        XCTAssertEqual(matrix.currentState.audioMasterGain, 0.0)
    }
}
