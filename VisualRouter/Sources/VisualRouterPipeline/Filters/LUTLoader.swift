import Foundation
import CoreImage
import CoreGraphics
import OSLog

private let logger = Logger(subsystem: "com.visualrouter.pipeline", category: "LUTLoader")

// MARK: - LUTLoader

/// Loads 3D Look-Up Table (LUT) files for professional color grading.
///
/// Supports `.cube` format (Adobe/Resolve standard) and converts to
/// `CIColorCubeWithColorSpace` filter for real-time application.
public final class LUTLoader: Sendable {

    public init() {}

    // MARK: - .cube File Loading

    /// Loads a `.cube` LUT file and returns a configured CIFilter.
    ///
    /// - Parameter url: Path to the `.cube` file.
    /// - Returns: A `CIColorCubeWithColorSpace` CIFilter ready for use.
    public func loadCubeFile(at url: URL) throws -> CIFilter {
        let content = try String(contentsOf: url, encoding: .utf8)
        let lines = content.components(separatedBy: .newlines)

        var lutSize: Int = 0
        var cubeData: [Float] = []

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // Skip comments and empty lines
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }

            // Parse LUT_3D_SIZE
            if trimmed.hasPrefix("LUT_3D_SIZE") {
                let parts = trimmed.split(separator: " ")
                if parts.count >= 2, let size = Int(parts[1]) {
                    lutSize = size
                    cubeData.reserveCapacity(lutSize * lutSize * lutSize * 4)
                }
                continue
            }

            // Skip other metadata lines (TITLE, DOMAIN_MIN, DOMAIN_MAX)
            if trimmed.hasPrefix("TITLE") || trimmed.hasPrefix("DOMAIN_MIN") || trimmed.hasPrefix("DOMAIN_MAX") {
                continue
            }

            // Parse RGB triplets
            let components = trimmed.split(separator: " ").compactMap { Float($0) }
            if components.count >= 3 {
                cubeData.append(components[0]) // R
                cubeData.append(components[1]) // G
                cubeData.append(components[2]) // B
                cubeData.append(1.0)           // A (full opacity)
            }
        }

        guard lutSize > 0 else {
            throw LUTError.invalidFormat("Missing LUT_3D_SIZE in \(url.lastPathComponent)")
        }

        let expectedCount = lutSize * lutSize * lutSize * 4
        guard cubeData.count == expectedCount else {
            throw LUTError.invalidFormat(
                "Expected \(expectedCount) values for \(lutSize)³ LUT, got \(cubeData.count) in \(url.lastPathComponent)"
            )
        }

        // Convert to Data for CIColorCubeWithColorSpace
        let cubeDataBytes = cubeData.withUnsafeBufferPointer { buffer in
            Data(buffer: buffer)
        }

        guard let filter = CIFilter(name: "CIColorCubeWithColorSpace") else {
            throw LUTError.filterUnavailable("CIColorCubeWithColorSpace filter not available")
        }

        filter.setValue(lutSize, forKey: "inputCubeDimension")
        filter.setValue(cubeDataBytes, forKey: "inputCubeData")
        filter.setValue(CGColorSpace(name: CGColorSpace.sRGB)!, forKey: "inputColorSpace")

        logger.info("Loaded \(lutSize)³ LUT from \(url.lastPathComponent) (\(cubeData.count) values)")
        return filter
    }

    // MARK: - Identity LUT Generation

    /// Generates an identity (no-op) 3D LUT of the specified size.
    ///
    /// Useful for testing or as a baseline before applying adjustments.
    public func generateIdentityLUT(size: Int = 33) -> CIFilter? {
        var data = [Float]()
        data.reserveCapacity(size * size * size * 4)

        for b in 0..<size {
            for g in 0..<size {
                for r in 0..<size {
                    data.append(Float(r) / Float(size - 1))
                    data.append(Float(g) / Float(size - 1))
                    data.append(Float(b) / Float(size - 1))
                    data.append(1.0)
                }
            }
        }

        let cubeDataBytes = data.withUnsafeBufferPointer { Data(buffer: $0) }

        guard let filter = CIFilter(name: "CIColorCubeWithColorSpace") else { return nil }
        filter.setValue(size, forKey: "inputCubeDimension")
        filter.setValue(cubeDataBytes, forKey: "inputCubeData")
        filter.setValue(CGColorSpace(name: CGColorSpace.sRGB)!, forKey: "inputColorSpace")

        return filter
    }
}

// MARK: - LUTError

/// Errors during LUT loading.
public enum LUTError: Error, LocalizedError, Sendable {
    case invalidFormat(String)
    case filterUnavailable(String)

    public var errorDescription: String? {
        switch self {
        case .invalidFormat(let msg): return "Invalid LUT format: \(msg)"
        case .filterUnavailable(let msg): return "Filter unavailable: \(msg)"
        }
    }
}
