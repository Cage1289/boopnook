import Foundation
import Testing
import RimCore
import TestSupport

/// Regression tests for failure modes documented upstream. See docs/audit.md.
@MainActor
@Suite struct EventTapRecoveryTests {
    func tapped() -> (Harness, Lease?) {
        let h = Harness()
        h.probe.statuses[.accessibility] = .granted
        return (h, h.services.taps.subscribe(mask: EventTapHub.mask(1), mayModify: true) { _ in .pass })
    }

    @Test func aTapThatKeepsTimingOutIsRearmedWithBackoff() {
        let (h, lease) = tapped()
        h.taps.disable(.timeout)
        #expect(h.taps.reenables == 1, "the first timeout is re-armed at once")
        h.taps.disable(.timeout)
        #expect(h.taps.reenables == 1, "a repeat must wait")
        h.scheduler.advance(by: 0.5)
        #expect(h.taps.reenables == 2)
        h.taps.disable(.timeout)
        h.scheduler.advance(by: 0.5)
        #expect(h.taps.reenables == 2, "the delay doubles")
        h.scheduler.advance(by: 0.5)
        #expect(h.taps.reenables == 3)
        lease?.cancel()
    }

    @Test func aRevokedPermissionRemovesTheTapInsteadOfRearming() {
        let (h, lease) = tapped()
        h.probe.statuses[.accessibility] = .denied
        h.taps.disable(.userInput)
        #expect(h.taps.reenables == 0)
        #expect(!h.taps.isLive)
        lease?.cancel()
    }
}

@Suite struct AuthLinkTests {
    @Test(arguments: [
        "https://bucket.s3.amazonaws.com/f?X-Amz-Signature=abc&utm_source=mail",
        "https://app.example.com/verify?expires=1&signature=abc&utm_campaign=x",
        "https://account.example.com/magic?token=abc123&utm_source=mail",
        "https://acct.blob.core.windows.net/c/f?sv=1&sig=abc%3D&fbclid=z",
    ])
    func signedAndOneTimeLinksAreNotTouched(link: String) {
        #expect(URLSanitizer.clean(link)?.url == link)
    }
}

@Suite struct SecretFilterTests {
    @Test(arguments: [
        "max_tokens = 4000",
        "token_count: 128000",
        "Password: see the team vault",
    ])
    func ordinaryTextMentioningCredentialsIsKept(text: String) {
        #expect(!ClipboardPolicy.looksSecret(text))
    }

    @Test(arguments: [
        "export SECRET_KEY=s3cr3tvalue99", "\"api_key\": \"sk_live_9f8a7b6c\"",
        "Authorization: Bearer eyJhbGciOiJIUzI1NiJ9", "password=hunter2hunter2",
    ])
    func realAssignmentsAreStillCaught(text: String) {
        #expect(ClipboardPolicy.looksSecret(text))
    }
}

@Suite struct StackedDisplayTests {
    let lower = ScreenInfo(uuid: "lower", frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                           visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 945), isPrimary: true)
    let upper = ScreenInfo(uuid: "upper", frame: CGRect(x: 0, y: 982, width: 1512, height: 982),
                           visibleFrame: CGRect(x: 0, y: 982, width: 1512, height: 957))

    /// The top pixel row of the lower display flips to y == its maxY, which is
    /// also the upper display's minY.
    @Test func sharedEdgeBelongsToTheLowerDisplayWhateverTheListOrder() {
        let corner = CGPoint(x: 0, y: 982)
        #expect(SnapGeometry.zone(at: corner, screens: [upper, lower])?.0.uuid == "lower")
    }
}

@MainActor
@Suite struct ScopeGrowthTests {
    @Test func replacedTimersDoNotAccumulate() {
        let scope = ModuleScope()
        var pending: Lease?
        for _ in 0..<1000 {
            pending?.cancel()
            let lease = Lease {}
            scope.hold(lease)
            pending = lease
        }
        #expect(scope.count == 1)
    }
}
