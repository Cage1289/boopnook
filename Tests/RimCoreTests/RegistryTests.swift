import Testing
import RimCore
import TestSupport

private struct Ping: RimEvent {}
private struct Boom: Error {}

/// Takes one of everything, so teardown has something to prove.
private final class Greedy: RimModule {
    static let id = ModuleID("greedy")
    static let title = "Greedy"
    static let requiredPermissions: Set<Permission> = [.accessibility]
    static let estimatedIdleCost = IdleCost(wakeupsPerSecond: 1, usesEventTap: true)
    static let exclusiveResources: Set<ExclusiveResource> = [.windowControl]
    static let chord = Chord(Chord.leftArrow, [.control, .option])
    let context: ModuleContext
    var fails = false
    init(context: ModuleContext) { self.context = context }
    func start() throws {
        context.subscribe(Ping.self) { _ in }
        _ = context.every(1) {}
        context.bind(Self.chord, action: "left") {}
        context.tap(mask: EventTapHub.mask(2)) { _ in .pass }
        if fails { throw Boom() }
    }
    func stop() {}
}

private final class Rival: RimModule {
    static let id = ModuleID("rival")
    static let title = "Rival"
    static let estimatedIdleCost = IdleCost.none
    static let exclusiveResources: Set<ExclusiveResource> = [.windowControl]
    init() {}
    func start() throws {}
    func stop() {}
}

private final class Audio: RimModule {
    static let id = ModuleID("audio")
    static let title = "Audio"
    static let requiredPermissions: Set<Permission> = [.audioCapture]
    static let estimatedIdleCost = IdleCost.none
    init() {}
    func start() throws {}
    func stop() {}
}

@MainActor
@Suite struct RegistryTests {
    @Test func disabledModuleIsNeverCreated() {
        let h = Harness()
        var made = 0
        h.registry.register(Greedy.self) { made += 1; return Greedy(context: $0) }
        h.registry.reconcile()
        #expect(made == 0)
        #expect(h.services.permissions.pollingInterval == nil)
        #expect(h.scheduler.activeCount == 0)
    }

    @Test func stopsLookingCloselyForAPermissionNobodyGives() {
        let h = Harness()
        let broker = h.services.permissions
        broker.claim([.accessibility], for: ModuleID("a"))
        #expect(broker.pollingInterval == PermissionBroker.pendingInterval)
        h.scheduler.advance(by: PermissionBroker.pendingInterval * Double(PermissionBroker.patience) + 1)
        #expect(broker.pollingInterval == PermissionBroker.settledInterval)
        broker.request(.accessibility)
        #expect(broker.pollingInterval == PermissionBroker.pendingInterval, "asked again, it is worth watching")
    }

    @Test func blockedUntilGrantedThenStoppedOnRevoke() {
        let h = Harness()
        h.registry.register(Greedy.self) { Greedy(context: $0) }
        h.registry.setEnabled(Greedy.id, true, userInitiated: true)
        #expect(h.registry.state(of: Greedy.id) == .blocked(missing: [.accessibility]))
        #expect(h.probe.requested == [.accessibility])
        #expect(!h.taps.isLive)

        h.probe.statuses[.accessibility] = .granted
        h.scheduler.advance(by: PermissionBroker.pendingInterval)
        #expect(h.registry.state(of: Greedy.id) == .running)
        #expect(h.taps.isLive)

        h.probe.statuses[.accessibility] = .denied
        h.scheduler.advance(by: PermissionBroker.settledInterval)
        #expect(h.registry.state(of: Greedy.id) == .blocked(missing: [.accessibility]))
        #expect(!h.taps.isLive)
        #expect(h.hotkeys.active.isEmpty)
    }

    @Test func enablingAtLaunchNeverPrompts() {
        let h = Harness()
        h.enablement.enabled = [Greedy.id.rawValue]
        h.registry.register(Greedy.self) { Greedy(context: $0) }
        h.registry.reconcile()
        #expect(h.probe.requested.isEmpty)
    }

    @Test func unknownPermissionDoesNotBlock() {
        let h = Harness()
        h.probe.statuses[.audioCapture] = .unknown
        h.registry.register(Audio.self) { _ in Audio() }
        h.registry.setEnabled(Audio.id, true)
        #expect(h.registry.state(of: Audio.id) == .running)
    }

    @Test func disablingReleasesTheObjectAndEverythingItHeld() {
        let h = Harness()
        h.probe.statuses[.accessibility] = .granted
        h.registry.register(Greedy.self) { Greedy(context: $0) }
        let baseline = h.services.bus.subscriberCount
        h.registry.setEnabled(Greedy.id, true)
        weak let instance = h.registry.instance(of: Greedy.id) as? Greedy
        #expect(instance != nil)

        h.registry.setEnabled(Greedy.id, false)
        #expect(instance == nil, "a disabled module must be freed, not just idled")
        #expect(h.services.bus.subscriberCount == baseline)
        #expect(h.hotkeys.active.isEmpty)
        #expect(h.services.taps.subscriberCount == 0)
        #expect(!h.taps.isLive)
        #expect(h.scheduler.activeCount == 0)
    }

    @Test func failedStartLeaksNothing() {
        let h = Harness()
        h.probe.statuses[.accessibility] = .granted
        h.registry.register(Greedy.self) { let m = Greedy(context: $0); m.fails = true; return m }
        h.registry.setEnabled(Greedy.id, true)
        guard case .failed = h.registry.state(of: Greedy.id) else { Issue.record("expected failure"); return }
        #expect(h.hotkeys.active.isEmpty)
        #expect(h.services.taps.subscriberCount == 0)
    }

    @Test func onlyOneOwnerOfAResourceAndItHandsOver() {
        let h = Harness()
        h.probe.statuses[.accessibility] = .granted
        h.registry.register(Greedy.self) { Greedy(context: $0) }
        h.registry.register(Rival.self) { _ in Rival() }
        h.registry.setEnabled(Greedy.id, true)
        h.registry.setEnabled(Rival.id, true)
        #expect(h.registry.state(of: Rival.id) == .conflicted(with: Greedy.id))
        h.registry.setEnabled(Greedy.id, false)
        #expect(h.registry.state(of: Rival.id) == .running)
    }
}

@MainActor
@Suite struct BrokerTests {
    @Test func oneTimerHoweverManyClaimants() {
        let h = Harness()
        let broker = h.services.permissions
        broker.claim([.accessibility], for: ModuleID("a"))
        broker.claim([.accessibility, .screenRecording], for: ModuleID("b"))
        #expect(h.scheduler.activeCount == 1)
        broker.release(ModuleID("a"))
        #expect(h.scheduler.activeCount == 1)
        broker.release(ModuleID("b"))
        #expect(h.scheduler.activeCount == 0)
    }

    @Test func observersHearOnlyRealChanges() {
        let h = Harness()
        var calls: [Set<Permission>] = []
        let lease = h.services.permissions.observe { calls.append($0) }
        h.services.permissions.claim([.accessibility], for: ModuleID("a"))
        h.services.permissions.refresh()
        #expect(calls.isEmpty)
        h.probe.statuses[.accessibility] = .granted
        h.services.permissions.refresh()
        #expect(calls == [[.accessibility]])
        lease.cancel()
    }
}
