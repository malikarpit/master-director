import XCTest
@testable import StreamRouterCore
@testable import StreamRouterTransport

final class FECTests: XCTestCase {
    func testSMPTEST2022_1ParityRecoveryRow() {
        let cols = 4
        let rows = 3
        let fec = FECMatrixController(dimensions: .init(columns: cols, rows: rows))

        var originalData: [[Data]] = []
        var seed: UInt8 = 10

        // Populate matrix with test payloads
        for r in 0..<rows {
            var rowList: [Data] = []
            for c in 0..<cols {
                let packet = Data([seed, seed &+ 1, seed &+ 2, seed &+ 3])
                rowList.append(packet)
                fec.setPacket(row: r, col: c, data: packet)
                seed &+= 4
            }
            originalData.append(rowList)
        }

        // Generate Parities
        let parities = fec.generateParityPackets()
        XCTAssertEqual(parities.count, rows + cols) // 3 row + 4 col parities

        // Simulate packet loss at row 1, col 2
        let lostRow = 1
        let lostCol = 2
        let expectedPacket = originalData[lostRow][lostCol]

        guard let lostRowParity = parities.first(where: {
            if case .row(let r) = $0.type, r == lostRow { return true }
            return false
        })?.payload else {
            XCTFail("Missing row parity")
            return
        }

        // Simulate receiver: all packets received except the lost one
        fec.reset()
        for r in 0..<rows {
            for c in 0..<cols {
                if r == lostRow && c == lostCol {
                    // Packet lost in transit
                    continue
                }
                fec.setPacket(row: r, col: c, data: originalData[r][c])
            }
        }
        fec.setRowParity(row: lostRow, data: lostRowParity)

        // Reconstruct lost packet via parity inversion
        let recovered = fec.recoverLostPacket(lostRow: lostRow, lostCol: lostCol)
        XCTAssertNotNil(recovered)
        XCTAssertEqual(recovered, expectedPacket)
    }

    func testByteWiseXORUtility() {
        let a = Data([0xFF, 0x00, 0xAA, 0x55])
        let b = Data([0x0F, 0xF0, 0xFF, 0x00])
        let expected = Data([0xF0, 0xF0, 0x55, 0x55])

        let result = FECMatrixController.xorBytes(a, b)
        XCTAssertEqual(result, expected)
    }
}
