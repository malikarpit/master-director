import XCTest
import CoreMedia
@testable import StreamRouterCore
@testable import StreamRouterCodec
@testable import MasterDirectorConduits

final class ZeroCopyConduitTests: XCTestCase {
    func testSPSCAudioRingBufferHighThroughput() {
        let conduit = AudioToTransmissionConduit(powerOfTwoCapacity: 4096)
        let sampleCount = 1000
        var inputSamples = [Float](repeating: 0, count: sampleCount)
        for i in 0..<sampleCount {
            inputSamples[i] = Float(i) * 0.001
        }

        // Producer Write
        let writeSuccess = inputSamples.withUnsafeBufferPointer { ptr in
            conduit.writeAudioSamples(samples: ptr.baseAddress!, count: sampleCount)
        }
        XCTAssertTrue(writeSuccess)

        var metrics = conduit.metrics
        XCTAssertEqual(metrics.availableRead, sampleCount)
        XCTAssertEqual(metrics.highWaterMark, sampleCount)
        XCTAssertEqual(metrics.overflowCount, 0)

        // Consumer Read
        var outputSamples = [Float](repeating: 0, count: sampleCount)
        let readCount = outputSamples.withUnsafeMutableBufferPointer { ptr in
            conduit.readAudioSamples(destination: ptr.baseAddress!, maxCount: sampleCount)
        }

        XCTAssertEqual(readCount, sampleCount)
        XCTAssertEqual(outputSamples[0], inputSamples[0], accuracy: 0.0001)
        XCTAssertEqual(outputSamples[500], inputSamples[500], accuracy: 0.0001)
        XCTAssertEqual(outputSamples[999], inputSamples[999], accuracy: 0.0001)

        metrics = conduit.metrics
        XCTAssertEqual(metrics.availableRead, 0)
    }

    func testSPSCAudioRingBufferWrapAroundMath() {
        let capacity = 512
        let conduit = AudioToTransmissionConduit(powerOfTwoCapacity: capacity)

        let block = [Float](repeating: 0.5, count: 400)
        // Write 400 samples
        _ = block.withUnsafeBufferPointer { ptr in
            conduit.writeAudioSamples(samples: ptr.baseAddress!, count: 400)
        }
        // Read 300 samples (leaves 100 in buffer)
        var readBuf = [Float](repeating: 0, count: 300)
        _ = readBuf.withUnsafeMutableBufferPointer { ptr in
            conduit.readAudioSamples(destination: ptr.baseAddress!, maxCount: 300)
        }

        // Write another 400 samples (crosses circular buffer boundary: 100 + 400 = 500 <= 512)
        let secondWrite = block.withUnsafeBufferPointer { ptr in
            conduit.writeAudioSamples(samples: ptr.baseAddress!, count: 400)
        }
        XCTAssertTrue(secondWrite)
        XCTAssertEqual(conduit.metrics.availableRead, 500)
    }

    func testSPSCBufferOverflowDetection() {
        let conduit = AudioToTransmissionConduit(powerOfTwoCapacity: 256)
        let excessBlock = [Float](repeating: 1.0, count: 300) // > 256

        let success = excessBlock.withUnsafeBufferPointer { ptr in
            conduit.writeAudioSamples(samples: ptr.baseAddress!, count: 300)
        }
        XCTAssertFalse(success)
        XCTAssertEqual(conduit.metrics.overflowCount, 1)
    }
}
