import XCTest
import CryptoKit
@testable import StreamRouterCore
@testable import StreamRouterTransport

final class TransportProtocolTests: XCTestCase {
    func testSRTARQAndEncryption() throws {
        let config = SRTTransportService.Config(
            latencyMs: 100,
            passphrase: "TopSecretPassword123",
            isHeadless: true
        )
        let srt = SRTTransportService(config: config)
        srt.start()

        let payload = "Broadcast Video NAL Packet".data(using: .utf8)!
        guard let sentPacket = srt.send(payload: payload) else {
            XCTFail("Failed to send packet")
            return
        }

        XCTAssertEqual(sentPacket.sequenceNumber, 0)
        XCTAssertNotEqual(sentPacket.payload, payload) // Encrypted via AES-GCM
        XCTAssertEqual(srt.queueDepth, 1)

        // Test NAK Retransmission
        let retransmitted = srt.handleNAK(lostSequenceNumber: 0)
        XCTAssertNotNil(retransmitted)
        XCTAssertEqual(retransmitted?.sequenceNumber, 0)

        // Test ACK clearance
        srt.handleACK(ackedSequenceNumber: 0)
        XCTAssertEqual(srt.queueDepth, 0)

        srt.stop()
    }

    func testWebRTCSDPOfferAndDataChannel() {
        let config = WebRTCTransportService.Config(isHeadless: true)
        let webrtc = WebRTCTransportService(config: config)

        let offer = webrtc.createOffer()
        XCTAssertTrue(offer.contains("v=0"))
        XCTAssertTrue(offer.contains("m=video"))
        XCTAssertTrue(offer.contains("m=audio"))
        XCTAssertTrue(offer.contains("m=application"))
        XCTAssertEqual(webrtc.connectionState, .connecting)

        webrtc.setRemoteAnswer("v=0\r\ns=MockAnswer")
        XCTAssertEqual(webrtc.connectionState, .connected)

        // DataChannel messaging
        var receivedData: Data?
        webrtc.onDataChannelMessage = { data in
            receivedData = data
        }

        let testMessage = "Fader_1=0.75".data(using: .utf8)!
        webrtc.injectIncomingDataChannelMessage(testMessage)
        XCTAssertEqual(receivedData, testMessage)

        webrtc.disconnect()
        XCTAssertEqual(webrtc.connectionState, .disconnected)
    }

    func testRTMPFLVMuxing() {
        let config = RTMPTransportService.Config(rtmpUrl: "rtmp://localhost/live", streamKey: "test", isHeadless: true)
        let rtmp = RTMPTransportService(config: config)
        rtmp.connect()

        XCTAssertEqual(rtmp.status, .publishing)

        let header = rtmp.generateHeaderAndMetadata(width: 1920, height: 1080, fps: 60.0, videoBitrateBps: 6000000, audioBitrateBps: 256000)
        XCTAssertEqual(header.prefix(3), Data([0x46, 0x4C, 0x56])) // "FLV"

        var sentBytes = 0
        rtmp.onBytesSent = { bytes in
            sentBytes += bytes
        }

        let nal = Data([0x65, 0x88, 0x84]) // IDR NAL
        rtmp.sendVideoTag(nalData: nal, isKeyframe: true, ptsMs: 1000)
        XCTAssertGreaterThan(sentBytes, 0)

        let aac = Data([0x21, 0x10])
        rtmp.sendAudioTag(aacData: aac, ptsMs: 1000)

        rtmp.stop()
        XCTAssertEqual(rtmp.status, .stopped)
    }

    func testAES67RTPMulticastFormatting() {
        let config = AES67RTPTransportService.Config(
            multicastAddress: "239.69.1.1",
            port: 5004,
            channelCount: 8,
            sampleRate: 48000,
            ssrc: 0xAABBCCDD,
            isHeadless: true
        )
        let aes67 = AES67RTPTransportService(config: config)
        aes67.start()

        let sdp = aes67.generateSDP()
        XCTAssertTrue(sdp.contains("c=IN IP4 239.69.1.1/32"))
        XCTAssertTrue(sdp.contains("a=rtpmap:98 L24/48000/8"))

        var receivedPacket: Data?
        aes67.onPacketTransmitted = { packet in
            receivedPacket = packet
        }

        let pcmData = Data(repeating: 0x12, count: 48 * 8 * 3) // 48 samples * 8 ch * 3 bytes (24-bit)
        aes67.sendAudioPacket(pcm24Samples: pcmData)

        XCTAssertNotNil(receivedPacket)
        // 12-byte RTP header + PCM payload
        XCTAssertEqual(receivedPacket?.count, 12 + pcmData.count)
        // Byte 0: V=2 -> 0x80
        XCTAssertEqual(receivedPacket?[0], 0x80)
        // Byte 1: PT=98 -> 0x62
        XCTAssertEqual(receivedPacket?[1], 0x62)

        aes67.stop()
    }
}
