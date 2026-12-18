import Testing
import Foundation
@testable import AudioRouterCore

@Suite("AudioRouterCore Domain Tests")
struct AudioRouterCoreDomainTests {

    @Test("Identifiers equality and hashing")
    func identifiers() {
        let dev1 = DeviceUID("BuiltInSpeakerDevice")
        let dev2: DeviceUID = "BuiltInSpeakerDevice"
        #expect(dev1 == dev2)
        #expect(dev1.description == "BuiltInSpeakerDevice")

        let bundle1 = BundleID("com.spotify.client")
        let bundle2: BundleID = "com.spotify.client"
        #expect(bundle1 == bundle2)

        let rev0 = GraphRevision(value: 0)
        let rev1 = rev0.next()
        #expect(rev0 < rev1)
        #expect(rev1.value == 1)
    }

    @Test("EventBus pub-sub")
    func eventBus() async {
        let bus = EventBus()
        let stream = await bus.subscribe()

        let dev = DeviceRecord(
            uid: "BuiltInSpeakerDevice",
            objectID: 42,
            name: "MacBook Speakers",
            manufacturer: "Apple Inc.",
            transportType: .builtIn,
            direction: .output,
            nominalSampleRate: 48000.0
        )

        let task = Task {
            var received: [any DomainEvent] = []
            for await event in stream {
                received.append(event)
                if received.count == 2 {
                    break
                }
            }
            return received
        }

        // Give stream a tiny moment to register continuation
        try? await Task.sleep(for: .milliseconds(20))

        await bus.publish(DeviceAppeared(device: dev))
        await bus.publish(GraphRevisionPublished(revision: GraphRevision(value: 1)))

        let events = await task.value
        #expect(events.count == 2)
        #expect(events[0] is DeviceAppeared)
        #expect(events[1] is GraphRevisionPublished)
    }

    @Test("ApplicationIdentity audio active detection")
    func appIdentity() {
        let p1 = ProcessRecord(processObjectID: 10, pid: 100, bundleID: "com.apple.Safari", isRunning: false)
        let p2 = ProcessRecord(processObjectID: 11, pid: 101, bundleID: "com.apple.Safari", isRunning: true)

        let app = ApplicationIdentity(
            bundleID: "com.apple.Safari",
            displayName: "Safari",
            processInstances: [p1, p2]
        )

        #expect(app.isAudioActive == true)
        #expect(app.processInstances.count == 2)
    }
}
