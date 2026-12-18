import Foundation

/// Trigger conditions evaluated when platform or engine events occur.
public enum AutomationCondition: Codable, Hashable, Sendable {
    case deviceConnected(nameOrUID: String)
    case deviceDisconnected(nameOrUID: String)
    case applicationLaunched(bundleID: String)
    case applicationTerminated(bundleID: String)
    case defaultDeviceChanged(nameOrUID: String)
    case profileActivated(profileID: ProfileID)
}

/// Action to dispatch through the public engine command facade when an automation rule fires.
public enum AutomationAction: Codable, Hashable, Sendable {
    case activateProfile(profileID: ProfileID)
    case setRouteGain(sourceSelector: SourceSelector, destinationSelector: DestinationSelector, gain: Float)
    case setRouteMuted(sourceSelector: SourceSelector, destinationSelector: DestinationSelector, isMuted: Bool)
    case enableRoute(sourceSelector: SourceSelector, destinationSelector: DestinationSelector)
}

/// Declarative automation rule mapping an event condition to an engine action with priority.
public struct AutomationRule: Identifiable, Codable, Hashable, Sendable {
    public let id: AutomationRuleID
    public var name: String
    public var isEnabled: Bool
    public var priority: Int
    public var condition: AutomationCondition
    public var action: AutomationAction

    public init(
        id: AutomationRuleID = AutomationRuleID(),
        name: String,
        isEnabled: Bool = true,
        priority: Int = 100,
        condition: AutomationCondition,
        action: AutomationAction
    ) {
        self.id = id
        self.name = name
        self.isEnabled = isEnabled
        self.priority = priority
        self.condition = condition
        self.action = action
    }
}
