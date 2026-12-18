import Foundation
import StreamRouterCore

/// SMPTE ST 2022-1 2-Dimensional XOR Forward Error Correction (FEC) Matrix Controller.
/// Arranges packets in a D-column by L-row grid to generate Column and Row parity packets,
/// enabling instantaneous recovery of up to 25% burst packet loss without ARQ retransmission delay.
public final class FECMatrixController: @unchecked Sendable {
    public struct MatrixDimensions: Sendable {
        public let columns: Int // D (e.g., 10)
        public let rows: Int    // L (e.g., 5)

        public var totalMediaPackets: Int { columns * rows }

        public init(columns: Int = 10, rows: Int = 5) {
            self.columns = max(1, columns)
            self.rows = max(1, rows)
        }
    }

    public struct FECPacket: Sendable {
        public enum ParityType: Sendable {
            case row(Int)
            case column(Int)
        }
        public let type: ParityType
        public let payload: Data
    }

    private let dimensions: MatrixDimensions
    private let lock = NSLock()
    private var grid: [[Data?]] // [row][col]
    private var rowParities: [Data?]
    private var colParities: [Data?]

    public init(dimensions: MatrixDimensions = MatrixDimensions()) {
        self.dimensions = dimensions
        self.grid = Array(repeating: Array(repeating: nil, count: dimensions.columns), count: dimensions.rows)
        self.rowParities = Array(repeating: nil, count: dimensions.rows)
        self.colParities = Array(repeating: nil, count: dimensions.columns)
    }

    /// Inserts a media packet at coordinate (row, col) in the active matrix.
    public func setPacket(row: Int, col: Int, data: Data) {
        lock.lock()
        defer { lock.unlock() }

        guard row >= 0 && row < dimensions.rows, col >= 0 && col < dimensions.columns else { return }
        grid[row][col] = data
    }

    /// Computes all SMPTE ST 2022-1 Row and Column XOR FEC parity packets.
    public func generateParityPackets() -> [FECPacket] {
        lock.lock()
        defer { lock.unlock() }

        var parities: [FECPacket] = []

        // 1. Generate Row FEC Parities: F_row,i = P_i,1 ^ P_i,2 ^ ... ^ P_i,D
        for r in 0..<dimensions.rows {
            var rowAccumulator: Data? = nil
            for c in 0..<dimensions.columns {
                if let p = grid[r][c] {
                    rowAccumulator = (rowAccumulator == nil) ? p : xorData(rowAccumulator!, p)
                }
            }
            if let rowParity = rowAccumulator {
                rowParities[r] = rowParity
                parities.append(FECPacket(type: .row(r), payload: rowParity))
            }
        }

        // 2. Generate Column FEC Parities: F_col,j = P_1,j ^ P_2,j ^ ... ^ P_L,j
        for c in 0..<dimensions.columns {
            var colAccumulator: Data? = nil
            for r in 0..<dimensions.rows {
                if let p = grid[r][c] {
                    colAccumulator = (colAccumulator == nil) ? p : xorData(colAccumulator!, p)
                }
            }
            if let colParity = colAccumulator {
                colParities[c] = colParity
                parities.append(FECPacket(type: .column(c), payload: colParity))
            }
        }

        return parities
    }

    /// Sets a received Row FEC parity packet into the controller for packet loss recovery.
    public func setRowParity(row: Int, data: Data) {
        lock.lock()
        defer { lock.unlock() }
        guard row >= 0 && row < dimensions.rows else { return }
        rowParities[row] = data
    }

    /// Sets a received Column FEC parity packet into the controller for packet loss recovery.
    public func setColumnParity(col: Int, data: Data) {
        lock.lock()
        defer { lock.unlock() }
        guard col >= 0 && col < dimensions.columns else { return }
        colParities[col] = data
    }

    /// Reconstructs a lost packet at (lostRow, lostCol) using Row or Column parity inversion.
    /// P_i,j = F_row,i ^ Sum_{k != j} P_i,k
    public func recoverLostPacket(lostRow: Int, lostCol: Int) -> Data? {
        lock.lock()
        defer { lock.unlock() }

        guard lostRow >= 0 && lostRow < dimensions.rows, lostCol >= 0 && lostCol < dimensions.columns else {
            return nil
        }

        // Strategy A: Recover via Row Parity
        if let rowParity = rowParities[lostRow] {
            var missingInRow = 0
            for c in 0..<dimensions.columns {
                if grid[lostRow][c] == nil { missingInRow += 1 }
            }

            if missingInRow == 1 { // Only lostCol is missing
                var acc = rowParity
                for c in 0..<dimensions.columns {
                    if c != lostCol, let existing = grid[lostRow][c] {
                        acc = xorData(acc, existing)
                    }
                }
                grid[lostRow][lostCol] = acc
                return acc
            }
        }

        // Strategy B: Recover via Column Parity
        if let colParity = colParities[lostCol] {
            var missingInCol = 0
            for r in 0..<dimensions.rows {
                if grid[r][lostCol] == nil { missingInCol += 1 }
            }

            if missingInCol == 1 { // Only lostRow is missing
                var acc = colParity
                for r in 0..<dimensions.rows {
                    if r != lostRow, let existing = grid[r][lostCol] {
                        acc = xorData(acc, existing)
                    }
                }
                grid[lostRow][lostCol] = acc
                return acc
            }
        }

        return nil
    }

    /// Resets the matrix buffer for the next transmission block.
    public func reset() {
        lock.lock()
        defer { lock.unlock() }

        for r in 0..<dimensions.rows {
            for c in 0..<dimensions.columns {
                grid[r][c] = nil
            }
            rowParities[r] = nil
        }
        for c in 0..<dimensions.columns {
            colParities[c] = nil
        }
    }

    // MARK: - Fast Byte-Wise XOR Utility

    public static func xorBytes(_ a: Data, _ b: Data) -> Data {
        let count = max(a.count, b.count)
        var result = Data(count: count)

        a.withUnsafeBytes { rawA in
            b.withUnsafeBytes { rawB in
                result.withUnsafeMutableBytes { rawOut in
                    guard let ptrA = rawA.bindMemory(to: UInt8.self).baseAddress,
                          let ptrB = rawB.bindMemory(to: UInt8.self).baseAddress,
                          let ptrOut = rawOut.bindMemory(to: UInt8.self).baseAddress else { return }

                    let minCount = min(a.count, b.count)
                    for i in 0..<minCount {
                        ptrOut[i] = ptrA[i] ^ ptrB[i]
                    }
                    if a.count > minCount {
                        for i in minCount..<a.count {
                            ptrOut[i] = ptrA[i]
                        }
                    } else if b.count > minCount {
                        for i in minCount..<b.count {
                            ptrOut[i] = ptrB[i]
                        }
                    }
                }
            }
        }

        return result
    }

    private func xorData(_ a: Data, _ b: Data) -> Data {
        FECMatrixController.xorBytes(a, b)
    }
}
