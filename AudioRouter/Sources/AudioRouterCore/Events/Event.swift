import Foundation
/// Marker protocol for all domain events across AudioRouter.
public protocol DomainEvent: Sendable {}

// ── Discovery Events ──

public struct DeviceAppeared: DomainEvent {
    public let device: DeviceRecord

    public init(device: DeviceRecord) {
        self.device = device
    }
}

public struct DeviceDisappeared: DomainEvent {
    public let uid: DeviceUID

    public init(uid: DeviceUID) {
        self.uid = uid
    }
}

public struct DevicePropertyChanged: DomainEvent {
    public let uid: DeviceUID
    public let device: DeviceRecord

    public init(uid: DeviceUID, device: DeviceRecord) {
        self.uid = uid
        self.device = device
    }
}

public struct ProcessAppeared: DomainEvent {
    public let process: ProcessRecord

    public init(process: ProcessRecord) {
        self.process = process
    }
}

public struct ProcessDisappeared: DomainEvent {
    public let processObjectID: PlatformObjectHandle

    public init(processObjectID: PlatformObjectHandle) {
        self.processObjectID = processObjectID
    }
}

// ── Route Events ──

public struct RouteStateChanged: DomainEvent {
    public let routeID: RouteID
    public let previousState: RouteActualState
    public let newState: RouteActualState

    public init(
        routeID: RouteID,
        previousState: RouteActualState,
        newState: RouteActualState
    ) {
        self.routeID = routeID
        self.previousState = previousState
        self.newState = newState
    }
}

public struct GraphRevisionPublished: DomainEvent {
    public let revision: GraphRevision

    public init(revision: GraphRevision) {
        self.revision = revision
    }
}

public struct AutoRecoveryFailed: DomainEvent {
    public let failedRevision: StateRevision
    public let affectedRouteIDs: [RouteID]
    public let errorDescription: String
    public let attemptCount: Int

    public init(
        failedRevision: StateRevision,
        affectedRouteIDs: [RouteID],
        errorDescription: String,
        attemptCount: Int
    ) {
        self.failedRevision = failedRevision
        self.affectedRouteIDs = affectedRouteIDs
        self.errorDescription = errorDescription
        self.attemptCount = attemptCount
    }
}
