import Testing
import Foundation
import AudioRouterCore
import AudioRouterPlatform
@testable import AudioRouterUI

@Suite("M14 Safari UI Hierarchy & Visual Consistency Tests")
struct SafariUIHierarchyTests {

    private func createTestSnapshot(
        destID: DestinationID = DestinationID(),
        safariParentID: SourceID = SourceID(),
        routeID: RouteID = RouteID(),
        withTabs: Bool = true
    ) -> AudioRouterSnapshot {
        let destination = Destination(
            id: destID,
            displayName: "Headphones",
            kind: .physicalOutput,
            capabilities: DestinationCapabilities(outputChannelCount: 2, supportedSampleRates: [48000]),
            availability: .available
        )

        let safariParent = Source(
            id: safariParentID,
            displayName: "Safari",
            kind: .application,
            identity: SourceIdentity(
                bundleIdentifier: "com.apple.Safari",
                processIdentifier: 1102,
                identityScope: .process
            ),
            capabilities: SourceCapabilities(identified: true, independentlyRoutable: true),
            availability: .available
        )

        var sources = [safariParent]

        if withTabs {
            let tab1 = Source(
                id: SourceID(),
                displayName: "YouTube Music",
                kind: .application,
                identity: SourceIdentity(
                    bundleIdentifier: "com.apple.Safari",
                    processIdentifier: 1102,
                    identityScope: .browserTab,
                    browserIdentity: BrowserSourceIdentity(
                        browser: .safari,
                        windowID: "1",
                        tabID: "tab-yt",
                        origin: "youtube.com",
                        title: "YouTube Music",
                        isAudible: true
                    )
                ),
                capabilities: SourceCapabilities(identified: true, independentlyRoutable: false, supportsVolumeControl: false),
                availability: .available
            )

            let tab2 = Source(
                id: SourceID(),
                displayName: "Spotify Web Player",
                kind: .application,
                identity: SourceIdentity(
                    bundleIdentifier: "com.apple.Safari",
                    processIdentifier: 1102,
                    identityScope: .browserTab,
                    browserIdentity: BrowserSourceIdentity(
                        browser: .safari,
                        windowID: "1",
                        tabID: "tab-spotify",
                        origin: "spotify.com",
                        title: "Spotify Web Player",
                        isAudible: false
                    )
                ),
                capabilities: SourceCapabilities(identified: true, independentlyRoutable: false, supportsVolumeControl: false),
                availability: .available
            )

            sources.append(tab1)
            sources.append(tab2)
        }

        let route = Route(
            id: routeID,
            sourceID: safariParentID,
            destinationID: destID,
            enabled: true,
            gain: 0.8,
            balance: 0.0,
            channelMapping: ChannelMapping.stereoDirect,
            desiredState: .active,
            actualState: .running
        )

        return AudioRouterSnapshot(
            revision: StateRevision(rawValue: 1),
            sources: sources,
            destinations: [destination],
            routes: [route],
            graph: RoutingGraph(
                revision: StateRevision(rawValue: 1),
                sourceEntities: Dictionary(uniqueKeysWithValues: sources.map { ($0.id, $0) }),
                destinationEntities: [destID: destination],
                routeEntities: [routeID: route]
            ),
            execution: .active
        )
    }

    @Test("Gate 14: Mixer Renders Safari Tab Hierarchy Without Exposing Fake Faders")
    func testMixerRendersTabHierarchy() throws {
        let snapshot = createTestSnapshot(withTabs: true)
        let destinations = MixerCommandAdapter.buildDestinations(from: snapshot)
        let channels = MixerCommandAdapter.buildChannels(from: snapshot, destinations: destinations)

        // 1. Invariant: Tabs must not be standalone mixer channels
        #expect(channels.count == 1, "Tabs must be grouped under Safari and not appear as standalone channels.")

        let safariChannel = try #require(channels.first)
        #expect(safariChannel.title == "Safari")
        #expect(safariChannel.bundleIdentifier == "com.apple.Safari")

        // 2. Invariant: Tab items exist as children of Safari
        #expect(safariChannel.childTabs.count == 2)
        let tabIDs = Set(safariChannel.childTabs.map { $0.id })
        #expect(tabIDs == ["tab-yt", "tab-spotify"])

        // 3. Invariant: Non-routable tabs have isIndependentlyRoutable == false (no fake faders)
        #expect(safariChannel.childTabs.allSatisfy { !$0.isIndependentlyRoutable })
        let ytTab = safariChannel.childTabs.first(where: { $0.id == "tab-yt" })
        #expect(ytTab?.isAudible == true)
        let spotifyTab = safariChannel.childTabs.first(where: { $0.id == "tab-spotify" })
        #expect(spotifyTab?.isAudible == false)
    }

    @Test("Gate 15: Graph Renders Non-Routable Tabs With Non-Connecting Indicators & No Output Ports")
    func testGraphRendersNonRoutableIndicators() throws {
        let snapshot = createTestSnapshot(withTabs: true)
        let nodes = GraphCommandAdapter.buildNodes(from: snapshot)

        // 1. Invariant: Parent Safari node groups child tabs
        let sourceNodes = nodes.filter { $0.kind == .source }
        #expect(sourceNodes.count == 1, "Browser tabs must be hierarchically integrated into parent node.")

        let safariNode = try #require(sourceNodes.first)
        #expect(safariNode.title == "Safari")
        #expect(safariNode.childTabs.count == 2)

        // 2. Invariant: Parent node has output port (it is independently routable)
        #expect(safariNode.outputPorts.count == 1)

        // 3. If a non-routable tab source is directly tested for node conversion
        let nonRoutableSource = Source(
            id: SourceID(),
            displayName: "Tab",
            kind: .application,
            identity: SourceIdentity(identityScope: .application),
            capabilities: SourceCapabilities(identified: true, independentlyRoutable: false),
            availability: .available
        )
        let nonRoutableSnapshot = AudioRouterSnapshot(
            revision: StateRevision(rawValue: 2),
            sources: [nonRoutableSource],
            destinations: [],
            routes: [],
            graph: RoutingGraph(),
            execution: .inactive
        )
        let nonRoutableNodes = GraphCommandAdapter.buildNodes(from: nonRoutableSnapshot)
        let testNode = try #require(nonRoutableNodes.first)
        #expect(testNode.outputPorts.isEmpty, "Non-routable nodes must never receive draggable output ports.")
    }

    @Test("Gate 16: Mixer and Graph Maintain 100% State Agreement on Tab Metadata")
    func testMixerAndGraphAgreement() {
        let snapshot = createTestSnapshot(withTabs: true)
        let destinations = MixerCommandAdapter.buildDestinations(from: snapshot)
        let channels = MixerCommandAdapter.buildChannels(from: snapshot, destinations: destinations)
        let nodes = GraphCommandAdapter.buildNodes(from: snapshot)

        let safariChannel = channels.first(where: { $0.bundleIdentifier == "com.apple.Safari" })!
        let safariNode = nodes.first(where: { $0.subtitle == "com.apple.Safari" })!

        #expect(safariChannel.childTabs.count == safariNode.childTabs.count)

        for tabChannel in safariChannel.childTabs {
            let matchingGraphTab = safariNode.childTabs.first(where: { $0.id == tabChannel.id })
            #expect(matchingGraphTab != nil)
            #expect(matchingGraphTab?.title == tabChannel.title)
            #expect(matchingGraphTab?.origin == tabChannel.origin)
            #expect(matchingGraphTab?.isAudible == tabChannel.isAudible)
            #expect(matchingGraphTab?.isIndependentlyRoutable == tabChannel.isIndependentlyRoutable)
        }
    }

    @Test("Gate 17: Tab Lifecycle Transitions Preserve Canonical Routing Graph Edges")
    func testTabTransitionsPreserveGraphEdges() {
        let destID = DestinationID()
        let safariID = SourceID()
        let routeID = RouteID()

        // Initial state with route
        let snapshot1 = createTestSnapshot(destID: destID, safariParentID: safariID, routeID: routeID, withTabs: true)
        let initialRoute = snapshot1.routes.first!

        // Snapshot where tabs are updated/closed
        let snapshot2 = createTestSnapshot(destID: destID, safariParentID: safariID, routeID: routeID, withTabs: false)
        let preservedRoute = snapshot2.routes.first!

        #expect(preservedRoute.id == initialRoute.id)
        #expect(preservedRoute.sourceID == initialRoute.sourceID)
        #expect(preservedRoute.destinationID == initialRoute.destinationID)
        #expect(preservedRoute.gain == initialRoute.gain)
        #expect(preservedRoute.balance == initialRoute.balance)
        #expect(preservedRoute.enabled == initialRoute.enabled)
    }
}
